//
//  ProfileView.swift
//  iOS_Project
//
//  Created by 신찬솔 on 10/13/24.
//

import SwiftUI
import SafariServices

struct ProfileView: View {
    @StateObject private var viewModel = ProfileViewModel()
    @EnvironmentObject var loginViewModel: LoginViewModel  // 전역 로그인 상태 사용
    @State private var showLogoutAlert = false // 로그아웃 알림 상태
    @State private var showPrivacyPolicy = false
    @Binding var isTabBarHidden: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading) {
                    if let profile = viewModel.profile {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(profile.name)
                                        .font(.title3)
                                        .fontWeight(.semibold)
                                    // 연결된 소셜 로그인 수단 배지 (이메일 계정은 표시 안 함)
                                    let providers = viewModel.linkedSocialProviders
                                    if !providers.isEmpty {
                                        HStack(spacing: 4) {
                                            ForEach(providers, id: \.providerID) { provider in
                                                SocialProviderLogo(provider: provider, size: 20)
                                            }
                                        }
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel(providers.map(\.displayName).joined(separator: ", ") + " 계정으로 로그인")
                                    }
                                }
                                // 이메일이 없으면 줄을 비우지 않아 이름이 세로 중앙에 위치
                                if !profile.email.trimmingCharacters(in: .whitespaces).isEmpty {
                                    Text(profile.email)
                                        .font(.subheadline)
                                        .foregroundColor(.gray)
                                }
                            }
                            Spacer()
                            NavigationLink(destination: EditProfileView(viewModel: viewModel)
                                .onAppear { isTabBarHidden = true }
                                .onDisappear { isTabBarHidden = false }, isActive: $viewModel.isEditing) {
                                Text("내 정보 수정")
                                    .font(.footnote)
                            }
                            .glassSecondaryAction()
                        }
                        .padding()
                        .glassSurface(radius: 12)
                        .padding(.horizontal)
                        .padding(.bottom, 15)
                        .padding(.top, 25)
                    }

                    // 계정
                    VStack(alignment: .leading, spacing: 20) {
                        Text("계정")
                            .font(.title3)
                            .padding(.top, 10)
                            .bold()
                        NavigationLink(destination: LoginMethodsView()
                            .onAppear { isTabBarHidden = true }
                            .onDisappear { isTabBarHidden = false }) {
                            HStack {
                                Image(systemName: "key")
                                    .font(.title2)
                                Text("로그인 수단 관리")
                                    .font(.body)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.gray)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.vertical, 8)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .glassSurface(radius: 16)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 15)

                    // 서비스 정보
                    VStack(alignment: .leading, spacing: 20) {
                        Text("서비스 정보")
                            .font(.title3)
                            .padding(.top,10)
                            .bold()
                        Button(action: {
                            showPrivacyPolicy = true
                        }) {
                            HStack {
                                Image(systemName: "person")
                                    .font(.title2)
                                Text("개인정보 처리방침")
                                    .font(.body)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.gray)
                            }
                            .padding(.vertical, 8)
                            .foregroundColor(.primary)
                        }
                        .sheet(isPresented: $showPrivacyPolicy) {
                            SafariView(url: URL(string: "https://www.notion.so/1c3bd8a38451804eb200f4fd5e19ca22?pvs=4")!)
                        }

                        NavigationLink(destination: ReportView()
                            .onAppear { isTabBarHidden = true }
                            .onDisappear { isTabBarHidden = false }) {
                            HStack {
                                Image(systemName: "message")
                                    .font(.title2)
                                Text("오류신고")
                                    .font(.body)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.gray)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.vertical, 8)

                        HStack {
                            Image(systemName: "info.circle")
                                .font(.title2)
                            Text("버전 정보")
                                .font(.body)
                            Spacer()
                            Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-")
                                .foregroundColor(.gray)
                        }
                        .padding(.vertical, 8)

                        // 로그아웃 버튼
                        HStack {
                            Spacer()
                            Button(action: {
                                showLogoutAlert = true
                            }) {
                                Text("로그아웃")
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                        }
                        .padding(.vertical)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .glassSurface(radius: 16)
                    .padding(.horizontal, 16)
                }
            }
            .background(GlassBackdrop())
            .toolbarBackground(.hidden, for: .navigationBar)
            .glassBarBackdrop()
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                viewModel.fetchUserProfile()
            }
            .alert(isPresented: $showLogoutAlert) {
                Alert(
                    title: Text("로그아웃 하시겠습니까?"),
                    primaryButton: .destructive(Text("로그아웃"), action: {
                        // ProfileViewModel의 logout() 대신 전역 LoginViewModel을 통해 로그아웃 처리
                        loginViewModel.signOut()
                    }),
                    secondaryButton: .cancel(Text("취소"))
                )
            }
        }
        .background(GlassBackdrop())
    }
}
