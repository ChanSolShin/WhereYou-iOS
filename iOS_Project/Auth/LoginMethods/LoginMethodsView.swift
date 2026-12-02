//
//  LoginMethodsView.swift
//  iOS_Project
//
//  Created by 최용훈 on 02/12/26.
//

import SwiftUI

// 설정 > 내 정보 수정 > 로그인 수단 관리
// 이메일 로그인(연결된 계정만 표시), Apple/Google 연결 상태와 연결·해제 버튼
struct LoginMethodsView: View {
    @StateObject private var viewModel = LoginMethodsViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("연결한 수단 중 어느 것으로든 같은 계정에 로그인할 수 있어요.")
                    .font(.footnote)
                    .foregroundColor(.gray)
                    .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    if let loginEmail = viewModel.loginEmail {
                        emailRow(loginEmail)
                        Divider()
                    }
                    ForEach(Array(SocialAuthProvider.allCases.enumerated()), id: \.element.providerID) { index, provider in
                        if index > 0 {
                            Divider()
                        }
                        socialRow(provider)
                    }
                }
                .padding(.horizontal)
                .glassSurface(radius: 16)

                if viewModel.showsUnlinkUnavailableNotice {
                    Text("로그인 수단이 하나뿐이면 해제할 수 없어요. 다른 수단을 먼저 연결해 주세요.")
                        .font(.footnote)
                        .foregroundColor(.gray)
                        .padding(.horizontal, 4)
                }
            }
            .padding()
        }
        .background(GlassBackdrop())
        .toolbarBackground(.hidden, for: .navigationBar)
        .glassBarBackdrop()
        .navigationTitle("로그인 수단 관리")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(viewModel.isProcessing)
        .overlay {
            if viewModel.isProcessing {
                ProgressView()
                    .accessibilityLabel("처리 중")
            }
        }
        .onAppear {
            viewModel.refresh()
        }
        .alert(
            viewModel.alert?.title ?? "",
            isPresented: Binding(
                get: { viewModel.alert != nil },
                set: { if !$0 { viewModel.alert = nil } }
            ),
            presenting: viewModel.alert
        ) { alert in
            alertActions(for: alert)
        } message: { alert in
            Text(alert.message)
        }
    }

    @ViewBuilder
    private func alertActions(for alert: LoginMethodsAlert) -> some View {
        switch alert {
        case .confirmUnlink(let provider):
            Button("취소", role: .cancel) {}
            Button("해제", role: .destructive) {
                // 확인 알림이 닫힌 뒤 로그인 창 표시 (닫히는 중인 알림 위에는 Google 로그인 화면을 띄울 수 없음)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    viewModel.unlink(provider)
                }
            }
        case .linked, .unlinked, .linkFailure, .unlinkFailure:
            Button("확인", role: .cancel) {}
        }
    }

    // MARK: - 행

    private func emailRow(_ email: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope.fill")
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.gray))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("이메일")
                    .font(.body)
                Text(email)
                    .font(.footnote)
                    .foregroundColor(.gray)
            }
            Spacer()
            Text("연결됨")
                .font(.footnote)
                .foregroundColor(.gray)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func socialRow(_ provider: SocialAuthProvider) -> some View {
        let isLinked = viewModel.isLinked(provider)
        return HStack(spacing: 12) {
            SocialProviderLogo(provider: provider, size: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                    .font(.body)
                Text(isLinked ? "연결됨" : "연결 안 됨")
                    .font(.footnote)
                    .foregroundColor(.gray)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if isLinked {
                Button("해제") {
                    viewModel.requestUnlink(provider)
                }
                .font(.footnote)
                .glassSecondaryAction()
                .disabled(!viewModel.canUnlink(provider))
                .accessibilityLabel("\(provider.displayName) 연결 해제")
            } else {
                Button("연결") {
                    viewModel.link(provider)
                }
                .font(.footnote)
                .glassSecondaryAction()
                .accessibilityLabel("\(provider.displayName) 연결")
            }
        }
        .padding(.vertical, 12)
    }
}

private extension LoginMethodsAlert {
    var title: String {
        switch self {
        case .linked(let provider): return "\(provider.displayName) 연결 완료"
        case .confirmUnlink(let provider): return "\(provider.displayName) 로그인을 해제할까요?"
        case .unlinked(let provider): return "\(provider.displayName) 연결 해제 완료"
        case .linkFailure: return "연결 실패"
        case .unlinkFailure: return "연결 해제 실패"
        }
    }

    var message: String {
        switch self {
        case .linked(let provider):
            return "이제 \(provider.displayName)로도 로그인할 수 있어요."
        case .confirmUnlink(let provider):
            return "해제하면 \(provider.displayName)로 이 계정에 로그인할 수 없어요.\n본인 확인을 위해 \(provider.displayName) 로그인을 한 번 더 진행합니다."
        case .unlinked(let provider):
            return "이제 \(provider.displayName)로는 로그인할 수 없어요."
        case .linkFailure(let message), .unlinkFailure(let message):
            return message
        }
    }
}
