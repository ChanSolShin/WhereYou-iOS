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
        .overlay {
            if let action = viewModel.passwordPrompt {
                PasswordAlertView(
                    isPresented: Binding(
                        get: { viewModel.passwordPrompt != nil },
                        set: { if !$0 { viewModel.passwordPrompt = nil } }
                    ),
                    onConfirm: { password in
                        viewModel.verifyWithPassword(action, password: password)
                    }
                )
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
        case .confirmLink(let provider):
            reauthButtons(for: .link(provider), methods: viewModel.linkReauthMethods(for: provider))
            Button("취소", role: .cancel) {}
        case .confirmUnlink(let provider):
            reauthButtons(for: .unlink(provider), methods: viewModel.unlinkReauthMethods(for: provider))
            Button("취소", role: .cancel) {}
        case .reauthFailure(_, let retry):
            Button("확인", role: .cancel) {
                // 비밀번호 불일치·빈 입력이면 같은 작업으로 입력창 다시 표시 (입력창의 취소로 종료)
                if let retry {
                    viewModel.retryPasswordPrompt(retry)
                }
            }
        case .linked, .unlinked, .linkFailure, .unlinkFailure:
            Button("확인", role: .cancel) {}
        }
    }

    // 본인 확인 수단 버튼 ("Google로 확인", "비밀번호로 확인" ...)
    @ViewBuilder
    private func reauthButtons(for action: LoginMethodAction, methods: [ReauthMethod]) -> some View {
        ForEach(methods, id: \.self) { method in
            Button("\(method.displayName)로 확인") {
                // 확인 알림이 닫힌 뒤 로그인 창 표시 (닫히는 중인 알림 위에는 Google 로그인 화면을 띄울 수 없음)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    viewModel.verify(action, with: method)
                }
            }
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
                    viewModel.requestLink(provider)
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
        case .confirmLink(let provider): return "\(provider.displayName) 계정을 연결할까요?"
        case .linked(let provider): return "\(provider.displayName) 연결 완료"
        case .confirmUnlink(let provider): return "\(provider.displayName) 로그인을 해제할까요?"
        case .unlinked(let provider, _): return "\(provider.displayName) 연결 해제 완료"
        case .linkFailure: return "연결 실패"
        case .unlinkFailure: return "연결 해제 실패"
        case .reauthFailure: return "본인 확인 실패"
        }
    }

    var message: String {
        switch self {
        case .confirmLink:
            return "연결하기 전에 지금 쓰는 로그인 수단으로 본인 확인을 진행합니다."
        case .linked(let provider):
            return "이제 \(provider.displayName)로도 로그인할 수 있어요."
        case .confirmUnlink(let provider):
            return "해제하면 \(provider.displayName)로 이 계정에 로그인할 수 없어요.\n본인 확인 방법을 선택해 주세요."
        case .unlinked(let provider, let note):
            let message = "이제 \(provider.displayName)로는 로그인할 수 없어요."
            return note.map { message + "\n" + $0 } ?? message
        case .linkFailure(let message), .unlinkFailure(let message), .reauthFailure(let message, _):
            return message
        }
    }
}
