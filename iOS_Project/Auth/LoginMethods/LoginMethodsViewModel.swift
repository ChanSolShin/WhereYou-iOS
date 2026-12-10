//
//  LoginMethodsViewModel.swift
//  iOS_Project
//
//  Created by 최용훈 on 02/12/26.
//

import SwiftUI
import FirebaseAuth

enum LoginMethodsAlert: Identifiable {
    case confirmLink(SocialAuthProvider)
    case linked(SocialAuthProvider)
    case confirmUnlink(SocialAuthProvider)
    // note: 완료 문구 뒤에 덧붙일 안내 (Apple 토큰 해지를 하지 못한 경우)
    case unlinked(SocialAuthProvider, note: String?)
    case linkFailure(String)
    case unlinkFailure(String)
    // retry: 확인 버튼을 누르면 비밀번호 입력창을 다시 띄울 작업 (nil이면 다시 띄우지 않음)
    case reauthFailure(String, retry: LoginMethodAction?)

    var id: String {
        switch self {
        case .confirmLink(let provider): return "confirmLink-\(provider.providerID)"
        case .linked(let provider): return "linked-\(provider.providerID)"
        case .confirmUnlink(let provider): return "confirmUnlink-\(provider.providerID)"
        case .unlinked(let provider, _): return "unlinked-\(provider.providerID)"
        case .linkFailure: return "linkFailure"
        case .unlinkFailure: return "unlinkFailure"
        case .reauthFailure: return "reauthFailure"
        }
    }
}

// 본인 확인 후 진행할 작업 (비밀번호 입력창에서 확인 후 이어서 진행)
enum LoginMethodAction: Equatable {
    case link(SocialAuthProvider)
    case unlink(SocialAuthProvider)
}

// 로그인 수단 관리 (현재 계정에 Apple/Google 연결·해제)
// 연결 상태는 Firebase Auth 기준, users.providers는 연결·해제 후 표시용으로 반영
@MainActor
final class LoginMethodsViewModel: ObservableObject {
    @Published private(set) var providerIDs: [String] = []
    @Published private(set) var loginEmail: String?
    @Published private(set) var isProcessing = false
    @Published var alert: LoginMethodsAlert?
    // 비밀번호로 본인 확인할 작업 (값이 있으면 비밀번호 입력창 표시)
    @Published var passwordPrompt: LoginMethodAction?

    init() {
        refresh()
    }

    func refresh() {
        let user = Auth.auth().currentUser
        providerIDs = user?.providerData.map(\.providerID) ?? []
        loginEmail = user?.providerData.first { $0.providerID == LoginMethodPolicy.passwordProviderID }?.email
    }

    func isLinked(_ provider: SocialAuthProvider) -> Bool {
        LoginMethodPolicy.isLinked(provider, providerIDs: providerIDs)
    }

    func canUnlink(_ provider: SocialAuthProvider) -> Bool {
        LoginMethodPolicy.canUnlink(provider, providerIDs: providerIDs)
    }

    // 연결된 소셜을 해제할 수 없는 계정 (해제 불가 안내)
    var showsUnlinkUnavailableNotice: Bool {
        LoginMethodPolicy.showsUnlinkUnavailableNotice(providerIDs: providerIDs)
    }

    private static let expiredSessionMessage = "로그인 정보가 만료되었어요. 다시 로그인한 뒤 시도해 주세요."

    // MARK: - 연결

    func requestLink(_ provider: SocialAuthProvider) {
        guard !isProcessing, !isLinked(provider) else { return }
        guard !linkReauthMethods(for: provider).isEmpty else {
            alert = .linkFailure(Self.expiredSessionMessage)
            return
        }
        alert = .confirmLink(provider)
    }

    // 연결 전 본인 확인 수단 (비밀번호 → 연결된 소셜)
    func linkReauthMethods(for provider: SocialAuthProvider) -> [ReauthMethod] {
        LoginMethodPolicy.linkReauthMethods(for: provider, providerIDs: providerIDs)
    }

    // 본인 확인 (비밀번호 또는 연결된 소셜) → 연결할 소셜 인증 → 연결
    private func link(_ provider: SocialAuthProvider, reauth: Reauth) {
        guard !isProcessing, !isLinked(provider) else { return }
        guard let user = Auth.auth().currentUser else {
            alert = .linkFailure(Self.expiredSessionMessage)
            return
        }

        isProcessing = true
        Task {
            defer { isProcessing = false }
            do {
                _ = try await reauthenticate(user, with: reauth)
            } catch {
                handleReauthFailure(error, method: reauth.method, action: .link(provider))
                return
            }
            if case .social = reauth {
                // 확인용 로그인 창이 닫힌 뒤 연결할 소셜 로그인 창 표시
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            do {
                let updatedUser = try await SocialAuthManager.link(user, with: provider)
                UserAuthInfo.sync(user: updatedUser)
                refresh()
                alert = .linked(provider)
            } catch {
                print("[LoginMethods] Link failed (provider: \(provider.providerID), code: \((error as NSError).code))")
                refresh()
                if let message = LoginMethodPolicy.linkFailureMessage(for: error, provider: provider) {
                    alert = .linkFailure(message)
                }
            }
        }
    }

    // MARK: - 해제

    func requestUnlink(_ provider: SocialAuthProvider) {
        guard canUnlink(provider) else { return }
        alert = .confirmUnlink(provider)
    }

    // 해제 전 본인 확인 수단 (해제할 수단 → 비밀번호 → 다른 소셜)
    func unlinkReauthMethods(for provider: SocialAuthProvider) -> [ReauthMethod] {
        LoginMethodPolicy.unlinkReauthMethods(for: provider, providerIDs: providerIDs)
    }

    // MARK: - 본인 확인 후 진행

    // 확인 알림에서 고른 수단으로 본인 확인 시작 (비밀번호는 입력창을 거쳐 verifyWithPassword로 진행)
    func verify(_ action: LoginMethodAction, with method: ReauthMethod) {
        switch method {
        case .password:
            passwordPrompt = action
        case .social(let provider):
            perform(action, reauth: .social(provider))
        }
    }

    func verifyWithPassword(_ action: LoginMethodAction, password: String) {
        guard !password.isEmpty else {
            handleReauthFailure(PasswordReauthError.empty, method: .password, action: action)
            return
        }
        perform(action, reauth: .password(password))
    }

    // 본인 확인 실패 알림이 닫힌 뒤 같은 작업으로 비밀번호 입력창 다시 표시
    func retryPasswordPrompt(_ action: LoginMethodAction) {
        Task {
            // 닫히는 중인 알림 위에 입력창이 겹치지 않도록 알림이 닫힌 뒤 표시
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard alert == nil, !isProcessing else { return }
            passwordPrompt = action
        }
    }

    private enum Reauth {
        case password(String)
        case social(SocialAuthProvider)

        var method: ReauthMethod {
            switch self {
            case .password: return .password
            case .social(let provider): return .social(provider)
            }
        }
    }

    private func perform(_ action: LoginMethodAction, reauth: Reauth) {
        switch action {
        case .link(let provider):
            link(provider, reauth: reauth)
        case .unlink(let provider):
            unlink(provider, reauth: reauth)
        }
    }

    // 본인 확인 (비밀번호 또는 연결된 소셜) → 해제
    // 해제할 수단으로 확인한 경우에만 Apple 토큰 해지 / Google 접근 권한 해제
    // 해지·권한 해제는 Firebase 연결이 끊긴 뒤라 실패해도 해제 결과는 유지 (로그만 남김)
    // 해지하지 못하면 Apple ID 설정의 "Apple로 로그인" 목록에 앱이 남음 (사용자가 직접 삭제 가능)
    private func unlink(_ provider: SocialAuthProvider, reauth: Reauth) {
        guard !isProcessing, canUnlink(provider) else { return }
        guard let user = Auth.auth().currentUser else {
            alert = .unlinkFailure(Self.expiredSessionMessage)
            return
        }

        isProcessing = true
        Task {
            defer { isProcessing = false }
            let social: SocialAuthResult?
            do {
                social = try await reauthenticate(user, with: reauth)
            } catch {
                handleReauthFailure(error, method: reauth.method, action: .unlink(provider))
                return
            }
            do {
                let updatedUser = try await SocialAuthManager.unlink(user, from: provider)
                UserAuthInfo.sync(user: updatedUser)
                refresh()
                var accessReleased = false
                if let social, LoginMethodPolicy.releasesProviderAccess(unlinking: provider, verifiedWith: reauth.method) {
                    accessReleased = await releaseProviderAccess(provider, social: social)
                } else if provider == .google {
                    // 다른 수단으로 확인한 경우 앱에 남은 Google 로그인 정보만 정리
                    GoogleAuthService.signOut()
                }
                let note = LoginMethodPolicy.unlinkCompletionNote(for: provider, providerAccessReleased: accessReleased)
                alert = .unlinked(provider, note: note)
            } catch {
                print("[LoginMethods] Unlink failed (provider: \(provider.providerID), code: \((error as NSError).code))")
                refresh()
                if let message = LoginMethodPolicy.unlinkFailureMessage(for: error, provider: provider) {
                    alert = .unlinkFailure(message)
                }
            }
        }
    }

    // MARK: - 본인 확인

    // 소셜로 확인하면 해지에 쓰는 인증 결과 반환, 비밀번호면 nil
    private func reauthenticate(_ user: FirebaseAuth.User, with reauth: Reauth) async throws -> SocialAuthResult? {
        switch reauth {
        case .password(let password):
            // 소셜이 함께 연결된 계정은 user.email이 소셜 이메일일 수 있어 비밀번호 로그인 이메일 사용
            guard let email = loginEmail else {
                throw NSError(domain: AuthErrorDomain, code: AuthErrorCode.userNotFound.rawValue)
            }
            let credential = EmailAuthProvider.credential(withEmail: email, password: password)
            _ = try await user.reauthenticate(with: credential)
            return nil
        case .social(let provider):
            return try await SocialAuthManager.reauthenticate(user, with: provider)
        }
    }

    private func handleReauthFailure(_ error: Error, method: ReauthMethod, action: LoginMethodAction) {
        print("[LoginMethods] Reauth failed (code: \((error as NSError).code))")
        guard let message = LoginMethodPolicy.reauthFailureMessage(for: error, method: method) else { return }
        let retry = LoginMethodPolicy.retriesPasswordPrompt(after: error, method: method) ? action : nil
        alert = .reauthFailure(message, retry: retry)
    }

    // Apple은 토큰 해지 성공 여부 반환, Google은 권한 해제 실패해도 안내가 없어 true
    private func releaseProviderAccess(_ provider: SocialAuthProvider, social: SocialAuthResult) async -> Bool {
        switch provider {
        case .apple:
            do {
                try await AppleAuthService.revokeToken(authorizationCode: social.authorizationCode)
                return true
            } catch {
                print("[LoginMethods] Apple token revoke failed (code: \((error as NSError).code))")
                return false
            }
        case .google:
            await GoogleAuthService.disconnect()
            return true
        }
    }
}
