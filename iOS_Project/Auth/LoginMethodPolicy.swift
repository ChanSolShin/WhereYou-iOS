//
//  LoginMethodPolicy.swift
//  iOS_Project
//
//  Created by 최용훈 on 02/12/26.
//

import Foundation
import FirebaseAuth

// 로그인 수단 관리 화면의 판단 로직 (연결 상태, 해제 가능 여부, 실패 안내 문구)
// Auth providerID 목록만 받아 판단 (화면·네트워크와 분리해 단위 테스트)
// 연결·해제 전 본인 확인에 쓸 수 있는 로그인 수단
enum ReauthMethod: Hashable {
    case password
    case social(SocialAuthProvider)

    var displayName: String {
        switch self {
        case .password: return "비밀번호"
        case .social(let provider): return provider.displayName
        }
    }
}

// 비밀번호 본인 확인을 Firebase에 보내기 전에 걸러낸 입력 오류
enum PasswordReauthError: Error {
    case empty
}

enum LoginMethodPolicy {
    static let passwordProviderID = "password"

    // 앱에서 로그인할 수 있는 수단 (phone은 로그인 화면이 없어 제외)
    // TODO: 카카오/네이버 - SocialAuthProvider case 추가 시 자동 포함
    static func loginProviderIDs(in providerIDs: [String]) -> Set<String> {
        let loginIDs = Set([passwordProviderID] + SocialAuthProvider.allCases.map(\.providerID))
        return Set(providerIDs).intersection(loginIDs)
    }

    static func isLinked(_ provider: SocialAuthProvider, providerIDs: [String]) -> Bool {
        providerIDs.contains(provider.providerID)
    }

    // 해제 후에도 로그인 수단이 1개 이상 남아야 해제 가능
    static func canUnlink(_ provider: SocialAuthProvider, providerIDs: [String]) -> Bool {
        isLinked(provider, providerIDs: providerIDs)
            && loginProviderIDs(in: providerIDs).count > 1
    }

    // MARK: - 본인 확인 수단

    // 현재 계정에 연결된 로그인 수단 (비밀번호 → 소셜 순)
    static func reauthMethods(providerIDs: [String]) -> [ReauthMethod] {
        let password: [ReauthMethod] = providerIDs.contains(passwordProviderID) ? [.password] : []
        let socials = SocialAuthProvider.allCases
            .filter { isLinked($0, providerIDs: providerIDs) }
            .map(ReauthMethod.social)
        return password + socials
    }

    // 연결 전 본인 확인: 현재 계정에 연결된 수단으로 확인 (이미 연결된 수단은 연결 대상 아님)
    // (로그인된 기기를 잠시 쥔 다른 사람이 자기 소셜 계정을 연결해 두지 못하도록)
    static func linkReauthMethods(for provider: SocialAuthProvider, providerIDs: [String]) -> [ReauthMethod] {
        guard !isLinked(provider, providerIDs: providerIDs) else { return [] }
        return reauthMethods(providerIDs: providerIDs)
    }

    // 해제 전 본인 확인: 해제할 수단을 맨 앞에, 남아 있는 다른 수단도 허용
    // (쓸 수 없게 된 소셜, 다른 사람이 연결해 둔 소셜도 계정 주인이 해제할 수 있도록)
    static func unlinkReauthMethods(for provider: SocialAuthProvider, providerIDs: [String]) -> [ReauthMethod] {
        guard isLinked(provider, providerIDs: providerIDs) else { return [] }
        let target = ReauthMethod.social(provider)
        return [target] + reauthMethods(providerIDs: providerIDs).filter { $0 != target }
    }

    // 해제할 수단으로 본인 확인한 경우에만 Apple 토큰 해지·Google 권한 해제 진행
    // (다른 수단으로 확인하면 해지에 필요한 Apple 인증 코드, Google 로그인 정보가 없음)
    static func releasesProviderAccess(unlinking provider: SocialAuthProvider, verifiedWith method: ReauthMethod) -> Bool {
        method == .social(provider)
    }

    // 해제 완료 알림에 덧붙일 안내 (nil이면 기본 문구만)
    // Apple 토큰 해지를 건너뛰었거나(다른 수단으로 확인) 실패하면 Apple ID 설정 목록에 앱이 남아 직접 삭제 안내
    static func unlinkCompletionNote(for provider: SocialAuthProvider, providerAccessReleased: Bool) -> String? {
        guard provider == .apple, !providerAccessReleased else { return nil }
        return "Apple ID 설정의 \"Apple로 로그인\" 목록에 앱이 남아 있으면 직접 삭제할 수 있어요."
    }

    // 해제 불가 안내 표시 여부: 연결된 소셜 중 해제할 수 없는 수단이 있을 때만
    // (소셜을 연결하지 않은 이메일 계정은 해제할 대상이 없어 표시 안 함)
    static func showsUnlinkUnavailableNotice(providerIDs: [String]) -> Bool {
        SocialAuthProvider.allCases.contains {
            isLinked($0, providerIDs: providerIDs) && !canUnlink($0, providerIDs: providerIDs)
        }
    }

    // 기존 계정 안내 뒤에 붙이는 연결 방법 (소셜 가입 중 기존 번호 확인, 같은 이메일 계정 로그인 실패)
    static func linkHint(for provider: SocialAuthProvider) -> String {
        "로그인한 뒤 설정 > 내 정보 수정 > 로그인 수단 관리에서 \(provider.displayName) 계정을 연결할 수 있어요."
    }

    // 소셜 가입 중 찾은 기존 계정에 붙일 연결 방법 (nil이면 붙이지 않음)
    // 한 계정에 같은 수단은 하나만 연결되므로 기존 계정에 이미 연결된 수단이면 안내하지 않음
    // existingProviderIDs: 기존 계정 users 문서의 providers (없는 기존 계정은 이메일 가입이라 빈 배열)
    static func existingAccountLinkHint(for provider: SocialAuthProvider, existingProviderIDs: [String]) -> String? {
        isLinked(provider, providerIDs: existingProviderIDs) ? nil : linkHint(for: provider)
    }

    // MARK: - 연결 실패 안내 (nil이면 알림 없음)

    static func linkFailureMessage(for error: Error, provider: SocialAuthProvider) -> String? {
        let name = provider.displayName
        if let socialError = error as? SocialAuthError {
            return socialError == .canceled ? nil : socialError.localizedDescription
        }
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else {
            return "\(name) 연결에 실패했어요. 잠시 후 다시 시도해 주세요."
        }
        switch code {
        case .credentialAlreadyInUse:
            // 가입을 시도하다 남은 임시 계정도 정리 전까지 같은 오류 (정리 함수가 30분 후 삭제)
            return "이미 다른 계정에 연결된 \(name) 계정이에요.\n방금 이 \(name) 계정으로 가입을 시도했다면 30분쯤 뒤에 다시 시도해 주세요."
        case .emailAlreadyInUse, .accountExistsWithDifferentCredential:
            // 소셜 계정의 이메일로 가입된 다른 계정이 있음 (임시 계정 정리와 무관해 기다려도 해결되지 않음)
            return "이 \(name) 계정과 같은 이메일로 가입된 다른 계정이 있어 연결할 수 없어요.\n다른 \(name) 계정으로 연결해 주세요."
        case .providerAlreadyLinked:
            return "이미 \(name) 계정이 연결되어 있어요."
        default:
            return commonFailureMessage(for: code) ?? "\(name) 연결에 실패했어요. 잠시 후 다시 시도해 주세요."
        }
    }

    // MARK: - 해제 실패 안내 (unlink 단계, nil이면 알림 없음)

    static func unlinkFailureMessage(for error: Error, provider: SocialAuthProvider) -> String? {
        let name = provider.displayName
        if let socialError = error as? SocialAuthError {
            return socialError == .canceled ? nil : socialError.localizedDescription
        }
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else {
            return "\(name) 연결 해제에 실패했어요. 잠시 후 다시 시도해 주세요."
        }
        switch code {
        case .noSuchProvider:
            return "이미 연결이 해제된 \(name) 계정이에요."
        default:
            return commonFailureMessage(for: code) ?? "\(name) 연결 해제에 실패했어요. 잠시 후 다시 시도해 주세요."
        }
    }

    // MARK: - 본인 확인 실패 안내 (재인증 단계, nil이면 알림 없음)

    static func reauthFailureMessage(for error: Error, method: ReauthMethod) -> String? {
        if error is PasswordReauthError {
            return "비밀번호를 입력해 주세요."
        }
        if let socialError = error as? SocialAuthError {
            return socialError == .canceled ? nil : socialError.localizedDescription
        }
        let nsError = error as NSError
        let fallback = "본인 확인에 실패했어요. 잠시 후 다시 시도해 주세요."
        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else {
            return fallback
        }
        switch (code, method) {
        case (.userMismatch, .social(let provider)):
            return "현재 계정에 연결된 \(provider.displayName) 계정이 아니에요.\n연결된 \(provider.displayName) 계정으로 다시 시도해 주세요."
        case (.wrongPassword, .password), (.invalidCredential, .password):
            return "비밀번호가 일치하지 않아요. 다시 시도해 주세요."
        case (.tooManyRequests, _):
            return "시도 횟수가 너무 많아요. 잠시 후 다시 시도해 주세요."
        default:
            return commonFailureMessage(for: code) ?? fallback
        }
    }

    // 비밀번호 본인 확인 실패 후 입력창을 다시 띄울지 (빈 입력, 비밀번호 불일치만)
    // 시도 횟수 초과, 네트워크 오류, 로그인 만료는 다시 입력해도 해결되지 않아 띄우지 않음
    static func retriesPasswordPrompt(after error: Error, method: ReauthMethod) -> Bool {
        guard method == .password else { return false }
        if error is PasswordReauthError {
            return true
        }
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else {
            return false
        }
        return code == .wrongPassword || code == .invalidCredential
    }

    // 연결·해제 공통 (로그인 만료, 네트워크)
    static func commonFailureMessage(for code: AuthErrorCode) -> String? {
        switch code {
        case .requiresRecentLogin, .userTokenExpired, .invalidUserToken, .userNotFound:
            return "로그인 정보가 만료되었어요. 다시 로그인한 뒤 시도해 주세요."
        case .networkError:
            return "네트워크 연결을 확인하고 다시 시도해 주세요."
        case .userDisabled:
            return "사용할 수 없는 계정입니다. 고객센터에 문의해 주세요."
        default:
            return nil
        }
    }
}
