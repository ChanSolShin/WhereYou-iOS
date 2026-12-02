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
    case failure(String)

    var id: String {
        switch self {
        case .linked(let provider): return "linked-\(provider.providerID)"
        case .failure: return "failure"
        }
    }
}

// 로그인 수단 관리 (현재 계정에 Apple/Google 연결)
// 연결 상태는 Firebase Auth 기준, users.providers는 연결 후 표시용으로 반영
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

    // MARK: - 연결

    func link(_ provider: SocialAuthProvider) {
        guard !isProcessing else { return }
        guard let user = Auth.auth().currentUser else {
            alert = .failure("로그인 정보가 만료되었어요. 다시 로그인한 뒤 시도해 주세요.")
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
                    alert = .failure(message)
                }
            }
        }
    }
}
