//
//  UserAuthInfo.swift
//  iOS_Project
//
//  Created by 최용훈 on 31/10/26.
//

import FirebaseAuth
import FirebaseFirestore

// users 문서의 로그인 수단 정보 (providers, loginEmail)
// providers: 연결된 로그인 수단 (표시용, 실제 권한은 Firebase Auth 기준)
// loginEmail: 비밀번호 로그인 이메일 (비밀번호 계정만, 이메일 찾기용)
enum UserAuthInfo {
    // Firebase Auth가 관리하는 로그인 수단
    // 그 외 값(카카오/네이버 등 서버 관리 값)은 동기화 시 유지
    private static let firebaseProviderIDs: Set<String> = ["password", "phone", "google.com", "apple.com"]

    // 현재 Auth 기준 providers, loginEmail 값
    static func fields(for user: FirebaseAuth.User, existing data: [String: Any]? = nil) -> [String: Any] {
        let authProviders = Set(user.providerData.map(\.providerID)).intersection(firebaseProviderIDs)
        let serverProviders = Set(data?["providers"] as? [String] ?? []).subtracting(firebaseProviderIDs)
        var fields: [String: Any] = ["providers": authProviders.union(serverProviders).sorted()]
        if let loginEmail = user.providerData.first(where: { $0.providerID == "password" })?.email {
            fields["loginEmail"] = loginEmail
        }
        return fields
    }

    // 기존 계정의 로그인 수단별 안내 문구 (소셜 가입의 기존 계정 안내, 이메일 찾기 결과)
    // providers가 없는 기존 계정은 모두 이메일 가입이므로 이메일 로그인 안내
    static func loginGuideMessage(for data: [String: Any]) -> String {
        let providers = data["providers"] as? [String] ?? []
        let socialProviders = SocialAuthProvider.allCases.filter { providers.contains($0.providerID) }

        if providers.isEmpty || providers.contains("password") {
            let loginEmail = data["loginEmail"] as? String ?? data["email"] as? String ?? ""
            let methods = ["이메일"] + socialProviders.map(\.displayName)
            return "\(maskedEmail(loginEmail)) 으로 가입된 계정이 있어요.\n\(methods.joined(separator: " 또는 "))로 로그인해 주세요."
        }
        if !socialProviders.isEmpty {
            let methods = socialProviders.map(\.displayName).joined(separator: " 또는 ")
            return "\(methods)로 가입된 계정이 있어요.\n\(methods)로 로그인해 주세요."
        }
        return "이미 가입된 계정이 있어요.\n기존 계정으로 로그인해 주세요."
    }

    // 비밀번호 로그인 이메일로 사용 중인지 (이메일 가입 중복 확인)
    // users.email은 소셜 가입·마이페이지에서 인증 없이 입력할 수 있어 로그인 이메일 기준으로 확인
    // - loginEmail이 같은 계정
    // - providers가 없는 기존 계정(backfill 전, 모두 이메일 가입)은 email이 로그인 이메일
    // 최종 중복 판단은 이메일 연결 시 Firebase Auth(emailAlreadyInUse)
    static func isLoginEmailInUse(_ email: String, completion: @escaping (Result<Bool, Error>) -> Void) {
        let users = Firestore.firestore().collection("users")
        users.whereField("loginEmail", isEqualTo: email).limit(to: 1).getDocuments { snapshot, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            if snapshot?.isEmpty == false {
                completion(.success(true))
                return
            }
            users.whereField("email", isEqualTo: email).getDocuments { snapshot, error in
                if let error = error {
                    completion(.failure(error))
                    return
                }
                let isLegacyLoginEmail = snapshot?.documents.contains { $0.data()["providers"] == nil } ?? false
                completion(.success(isLegacyLoginEmail))
            }
        }
    }

    // ab***@naver.com (아이디 앞 2글자만 표시)
    static func maskedEmail(_ email: String) -> String {
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2 else { return "***" }
        let visibleCount = parts[0].count > 2 ? 2 : 1
        return "\(parts[0].prefix(visibleCount))***@\(parts[1])"
    }

    // 기존 유저 backfill 및 로그인 수단 변경 반영 (값이 다를 때만 저장)
    // 실패해도 로그인 흐름은 막지 않음
    static func syncIfNeeded(user: FirebaseAuth.User, existing data: [String: Any]) {
        var update = fields(for: user, existing: data)
        let providersChanged = data["providers"] as? [String] != update["providers"] as? [String]
        let loginEmailChanged = data["loginEmail"] as? String != update["loginEmail"] as? String
        guard providersChanged || loginEmailChanged else { return }

        if update["loginEmail"] == nil {
            update["loginEmail"] = FieldValue.delete()
        }
        Firestore.firestore().collection("users").document(user.uid).setData(update, merge: true) { error in
            if let error = error {
                print("[Auth] Login provider sync failed (code: \((error as NSError).code))")
            }
        }
    }

    // 로그인 수단 연결·해제 후 반영 (본인 문서를 읽어 서버 관리 수단 유지)
    // 실패해도 다음 로그인·앱 실행 시 syncIfNeeded로 다시 맞춤
    static func sync(user: FirebaseAuth.User) {
        Firestore.firestore().collection("users").document(user.uid).getDocument { snapshot, error in
            guard let data = snapshot?.data() else {
                print("[Auth] Login provider sync read failed (code: \((error as NSError?)?.code ?? 0))")
                return
            }
            syncIfNeeded(user: user, existing: data)
        }
    }
}
