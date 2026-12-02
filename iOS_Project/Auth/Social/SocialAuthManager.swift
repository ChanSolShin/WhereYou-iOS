//
//  SocialAuthManager.swift
//  iOS_Project
//
//  Created by 최용훈 on 02/11/26.
//

import FirebaseAuth

// 소셜 인증 결과로 Firebase 로그인, 현재 계정 연결(link)·해제(unlink), 재인증(reauthenticate) 처리
enum SocialAuthManager {
    struct SignInResult {
        let user: FirebaseAuth.User
        let isNewUser: Bool
        let social: SocialAuthResult
    }

    static func service(for provider: SocialAuthProvider) -> SocialAuthService {
        switch provider {
        case .google: return GoogleAuthService()
        case .apple: return AppleAuthService()
        }
    }

    // 소셜 인증 → Firebase 로그인
    @MainActor
    static func signIn(with provider: SocialAuthProvider) async throws -> SignInResult {
        let social = try await service(for: provider).authorize()

        let authResult: AuthDataResult
        switch social.credential {
        case .firebase(let credential):
            authResult = try await Auth.auth().signIn(with: credential)
        }

        // Apple 이름은 최초 인증 시에만 제공되므로 바로 Auth displayName에 저장
        if let name = social.name, authResult.user.displayName?.isEmpty ?? true {
            let change = authResult.user.createProfileChangeRequest()
            change.displayName = name
            try? await change.commitChanges()
        }

        return SignInResult(
            user: authResult.user,
            isNewUser: authResult.additionalUserInfo?.isNewUser ?? false,
            social: social
        )
    }

    // 소셜 인증 → 현재 계정에 연결 (로그인 수단 관리)
    // 다른 계정에 이미 연결된 소셜 계정이면 Firebase가 credentialAlreadyInUse 오류 반환
    @MainActor
    static func link(_ user: FirebaseAuth.User, with provider: SocialAuthProvider) async throws -> FirebaseAuth.User {
        let social = try await service(for: provider).authorize()
        switch social.credential {
        case .firebase(let credential):
            return try await user.link(with: credential).user
        }
    }

    // 현재 계정에서 소셜 로그인 해제 (재인증, 토큰 해지는 호출한 쪽에서 먼저 처리)
    @MainActor
    static func unlink(_ user: FirebaseAuth.User, from provider: SocialAuthProvider) async throws -> FirebaseAuth.User {
        try await user.unlink(fromProvider: provider.providerID)
    }

    // 소셜 인증 → 현재 계정 재인증 (탈퇴, 로그인 수단 해제 전 본인 확인)
    // 다른 소셜 계정으로 인증하면 Firebase가 userMismatch 오류 반환
    @MainActor
    static func reauthenticate(_ user: FirebaseAuth.User, with provider: SocialAuthProvider) async throws -> SocialAuthResult {
        let social = try await service(for: provider).authorize()
        switch social.credential {
        case .firebase(let credential):
            _ = try await user.reauthenticate(with: credential)
        }
        return social
    }
}
