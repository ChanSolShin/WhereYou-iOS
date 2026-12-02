//
//  LoginMethodsViewModel.swift
//  iOS_Project
//
//  Created by 최용훈 on 02/12/26.
//

import SwiftUI
import FirebaseAuth

enum LoginMethodsAlert: Identifiable {
    case linked(SocialAuthProvider)
    case confirmUnlink(SocialAuthProvider)
    case unlinked(SocialAuthProvider)
    case linkFailure(String)
    case unlinkFailure(String)

    var id: String {
        switch self {
        case .linked(let provider): return "linked-\(provider.providerID)"
        case .confirmUnlink(let provider): return "confirmUnlink-\(provider.providerID)"
        case .unlinked(let provider): return "unlinked-\(provider.providerID)"
        case .linkFailure: return "linkFailure"
        case .unlinkFailure: return "unlinkFailure"
        }
    }
}

// 로그인 수단 관리 (현재 계정에 Apple/Google 연결·해제)
// 연결 상태는 Firebase Auth 기준, users.providers는 연결·해제 후 표시용으로 반영
@MainActor
final class LoginMethodsViewModel: ObservableObject {
    @Published private(set) var providerIDs: [String] = []
    @Published private(set) var loginEmail: String?
    @Published private(set) var isProcessing = false
    @Published var alert: LoginMethodsAlert?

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

    func link(_ provider: SocialAuthProvider) {
        guard !isProcessing else { return }
        guard let user = Auth.auth().currentUser else {
            alert = .linkFailure(Self.expiredSessionMessage)
            return
        }

        isProcessing = true
        Task {
            defer { isProcessing = false }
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

    // 해제할 소셜 계정으로 재인증 → 해제 → Apple 토큰 해지 / Google 접근 권한 해제
    // 해지·권한 해제는 Firebase 연결이 끊긴 뒤라 실패해도 해제 결과는 유지 (로그만 남김)
    // 해지 실패 시 Apple ID 설정의 "Apple로 로그인" 목록에 앱이 남음 (사용자가 직접 삭제 가능)
    func unlink(_ provider: SocialAuthProvider) {
        guard !isProcessing, canUnlink(provider) else { return }
        guard let user = Auth.auth().currentUser else {
            alert = .unlinkFailure(Self.expiredSessionMessage)
            return
        }

        isProcessing = true
        Task {
            defer { isProcessing = false }
            do {
                let social = try await SocialAuthManager.reauthenticate(user, with: provider)
                let updatedUser = try await SocialAuthManager.unlink(user, from: provider)
                UserAuthInfo.sync(user: updatedUser)
                refresh()
                await releaseProviderAccess(provider, social: social)
                alert = .unlinked(provider)
            } catch {
                print("[LoginMethods] Unlink failed (provider: \(provider.providerID), code: \((error as NSError).code))")
                refresh()
                if let message = LoginMethodPolicy.unlinkFailureMessage(for: error, provider: provider) {
                    alert = .unlinkFailure(message)
                }
            }
        }
    }

    private func releaseProviderAccess(_ provider: SocialAuthProvider, social: SocialAuthResult) async {
        switch provider {
        case .apple:
            try? await AppleAuthService.revokeToken(authorizationCode: social.authorizationCode)
        case .google:
            await GoogleAuthService.disconnect()
        }
    }
}
