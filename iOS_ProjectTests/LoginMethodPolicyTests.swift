//
//  LoginMethodPolicyTests.swift
//  iOS_ProjectTests
//
//  Created by 최용훈 on 02/12/26.
//

import XCTest
import FirebaseAuth
@testable import iOS_Project

final class LoginMethodPolicyTests: XCTestCase {

    // MARK: - 로그인 수단

    func testPhoneIsNotCountedAsLoginMethod() {
        let ids = LoginMethodPolicy.loginProviderIDs(in: ["phone", "password", "google.com"])
        XCTAssertEqual(ids, ["password", "google.com"])
    }

    func testUnknownProviderIsNotCountedAsLoginMethod() {
        let ids = LoginMethodPolicy.loginProviderIDs(in: ["phone", "apple.com", "github.com"])
        XCTAssertEqual(ids, ["apple.com"])
    }

    // MARK: - 해제 가능 여부

    func testEmailAccountCanUnlinkLinkedSocial() {
        let ids = ["phone", "password", "google.com"]
        XCTAssertTrue(LoginMethodPolicy.canUnlink(.google, providerIDs: ids))
    }

    func testSocialOnlyAccountCannotUnlinkLastLoginMethod() {
        // phone은 로그인 수단이 아니므로 Google이 유일한 로그인 수단
        let ids = ["phone", "google.com"]
        XCTAssertFalse(LoginMethodPolicy.canUnlink(.google, providerIDs: ids))
    }

    func testSocialOnlyAccountCanUnlinkOneOfTwoSocials() {
        let ids = ["phone", "google.com", "apple.com"]
        XCTAssertTrue(LoginMethodPolicy.canUnlink(.apple, providerIDs: ids))
        XCTAssertTrue(LoginMethodPolicy.canUnlink(.google, providerIDs: ids))
    }

    func testCannotUnlinkProviderThatIsNotLinked() {
        let ids = ["phone", "password", "google.com"]
        XCTAssertFalse(LoginMethodPolicy.canUnlink(.apple, providerIDs: ids))
    }

    func testIsLinked() {
        let ids = ["phone", "password", "apple.com"]
        XCTAssertTrue(LoginMethodPolicy.isLinked(.apple, providerIDs: ids))
        XCTAssertFalse(LoginMethodPolicy.isLinked(.google, providerIDs: ids))
    }

    // MARK: - 본인 확인 수단

    func testReauthMethodsListPasswordThenLinkedSocials() {
        let methods = LoginMethodPolicy.reauthMethods(providerIDs: ["phone", "google.com", "password", "apple.com"])
        XCTAssertEqual(methods, [.password, .social(.apple), .social(.google)])
    }

    func testEmailOnlyAccountReauthWithPassword() {
        XCTAssertEqual(LoginMethodPolicy.reauthMethods(providerIDs: ["phone", "password"]), [.password])
    }

    func testLinkReauthUsesCurrentMethods() {
        XCTAssertEqual(LoginMethodPolicy.linkReauthMethods(for: .google, providerIDs: ["phone", "password"]), [.password])
        XCTAssertEqual(LoginMethodPolicy.linkReauthMethods(for: .google, providerIDs: ["phone", "apple.com"]), [.social(.apple)])
    }

    func testLinkReauthIsEmptyForAlreadyLinkedProvider() {
        XCTAssertTrue(LoginMethodPolicy.linkReauthMethods(for: .google, providerIDs: ["phone", "google.com"]).isEmpty)
    }

    func testUnlinkReauthPutsTargetFirstAndAllowsOtherMethods() {
        let methods = LoginMethodPolicy.unlinkReauthMethods(for: .google, providerIDs: ["phone", "password", "apple.com", "google.com"])
        XCTAssertEqual(methods, [.social(.google), .password, .social(.apple)])
    }

    func testUnlinkReauthIsEmptyForUnlinkedProvider() {
        XCTAssertTrue(LoginMethodPolicy.unlinkReauthMethods(for: .apple, providerIDs: ["phone", "password"]).isEmpty)
    }

    func testProviderAccessIsReleasedOnlyWhenVerifiedWithSameProvider() {
        XCTAssertTrue(LoginMethodPolicy.releasesProviderAccess(unlinking: .apple, verifiedWith: .social(.apple)))
        XCTAssertFalse(LoginMethodPolicy.releasesProviderAccess(unlinking: .apple, verifiedWith: .password))
        XCTAssertFalse(LoginMethodPolicy.releasesProviderAccess(unlinking: .apple, verifiedWith: .social(.google)))
    }

    // MARK: - 해제 완료 안내

    func testAppleUnlinkWithoutRevokeAddsSettingsNote() throws {
        let note = try XCTUnwrap(LoginMethodPolicy.unlinkCompletionNote(for: .apple, providerAccessReleased: false))
        XCTAssertTrue(note.contains("\"Apple로 로그인\" 목록"))
    }

    func testAppleUnlinkWithRevokeHasNoNote() {
        XCTAssertNil(LoginMethodPolicy.unlinkCompletionNote(for: .apple, providerAccessReleased: true))
    }

    func testGoogleUnlinkHasNoNote() {
        XCTAssertNil(LoginMethodPolicy.unlinkCompletionNote(for: .google, providerAccessReleased: false))
        XCTAssertNil(LoginMethodPolicy.unlinkCompletionNote(for: .google, providerAccessReleased: true))
    }

    // MARK: - 본인 확인 실패 안내

    func testCanceledReauthShowsNoMessage() {
        XCTAssertNil(LoginMethodPolicy.reauthFailureMessage(for: SocialAuthError.canceled, method: .social(.apple)))
    }

    func testReauthWithAnotherSocialAccountExplainsMismatch() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.reauthFailureMessage(
            for: authError(.userMismatch), method: .social(.google)
        ))
        XCTAssertTrue(message.contains("현재 계정에 연결된 Google 계정이 아니에요"))
    }

    func testWrongPasswordIsExplained() throws {
        for code in [AuthErrorCode.wrongPassword, .invalidCredential] {
            let message = try XCTUnwrap(LoginMethodPolicy.reauthFailureMessage(for: authError(code), method: .password))
            XCTAssertTrue(message.contains("비밀번호가 일치하지 않아요"), "code: \(code.rawValue)")
        }
    }

    func testEmptyPasswordAsksForInput() {
        XCTAssertEqual(
            LoginMethodPolicy.reauthFailureMessage(for: PasswordReauthError.empty, method: .password),
            "비밀번호를 입력해 주세요."
        )
    }

    // MARK: - 비밀번호 입력창 다시 표시

    func testPasswordPromptRetriesAfterWrongOrEmptyPassword() {
        XCTAssertTrue(LoginMethodPolicy.retriesPasswordPrompt(after: PasswordReauthError.empty, method: .password))
        XCTAssertTrue(LoginMethodPolicy.retriesPasswordPrompt(after: authError(.wrongPassword), method: .password))
        XCTAssertTrue(LoginMethodPolicy.retriesPasswordPrompt(after: authError(.invalidCredential), method: .password))
    }

    func testPasswordPromptDoesNotRetryWhenReentryCannotHelp() {
        for code in [AuthErrorCode.tooManyRequests, .networkError, .requiresRecentLogin, .userTokenExpired, .userNotFound] {
            XCTAssertFalse(
                LoginMethodPolicy.retriesPasswordPrompt(after: authError(code), method: .password),
                "code: \(code.rawValue)"
            )
        }
        XCTAssertFalse(LoginMethodPolicy.retriesPasswordPrompt(after: NSError(domain: "SomeDomain", code: 1), method: .password))
    }

    func testSocialReauthNeverRetriesPasswordPrompt() {
        XCTAssertFalse(LoginMethodPolicy.retriesPasswordPrompt(after: authError(.invalidCredential), method: .social(.google)))
        XCTAssertFalse(LoginMethodPolicy.retriesPasswordPrompt(after: authError(.userMismatch), method: .social(.apple)))
    }

    func testUnknownReauthErrorShowsGenericMessage() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.reauthFailureMessage(
            for: NSError(domain: "SomeDomain", code: 1), method: .password
        ))
        XCTAssertTrue(message.contains("본인 확인에 실패"))
    }

    // MARK: - 해제 불가 안내

    func testEmailOnlyAccountShowsNoUnlinkNotice() {
        // 소셜을 연결하지 않은 이메일 계정은 해제할 대상이 없음
        XCTAssertFalse(LoginMethodPolicy.showsUnlinkUnavailableNotice(providerIDs: ["phone", "password"]))
    }

    func testSingleSocialAccountShowsUnlinkNotice() {
        XCTAssertTrue(LoginMethodPolicy.showsUnlinkUnavailableNotice(providerIDs: ["phone", "apple.com"]))
    }

    func testEmailAccountWithSocialShowsNoUnlinkNotice() {
        XCTAssertFalse(LoginMethodPolicy.showsUnlinkUnavailableNotice(providerIDs: ["phone", "password", "google.com"]))
    }

    func testTwoSocialAccountShowsNoUnlinkNotice() {
        XCTAssertFalse(LoginMethodPolicy.showsUnlinkUnavailableNotice(providerIDs: ["phone", "apple.com", "google.com"]))
    }

    // MARK: - 기존 계정 연결 안내

    func testLinkHintPointsToLoginMethodsScreenWithProviderName() {
        let hint = LoginMethodPolicy.linkHint(for: .google)
        XCTAssertTrue(hint.contains("설정 > 내 정보 수정 > 로그인 수단 관리"))
        XCTAssertTrue(hint.contains("Google 계정을 연결"))
    }

    func testExistingAccountWithoutProviderGetsLinkHint() {
        let hint = LoginMethodPolicy.existingAccountLinkHint(for: .google, existingProviderIDs: ["phone", "password"])
        XCTAssertEqual(hint, LoginMethodPolicy.linkHint(for: .google))
    }

    func testExistingAccountWithOtherSocialGetsLinkHint() {
        let hint = LoginMethodPolicy.existingAccountLinkHint(for: .apple, existingProviderIDs: ["phone", "google.com"])
        XCTAssertEqual(hint, LoginMethodPolicy.linkHint(for: .apple))
    }

    func testExistingAccountWithSameProviderGetsNoLinkHint() {
        // 기존 계정에 이미 Google이 연결되어 있으면 다른 Google 계정은 연결할 수 없음
        XCTAssertNil(LoginMethodPolicy.existingAccountLinkHint(for: .google, existingProviderIDs: ["phone", "password", "google.com"]))
    }

    func testLegacyAccountWithoutProvidersGetsLinkHint() {
        // providers가 없는 기존 계정(이메일 가입)
        XCTAssertNotNil(LoginMethodPolicy.existingAccountLinkHint(for: .apple, existingProviderIDs: []))
    }

    // MARK: - 연결 실패 안내

    func testCanceledLinkShowsNoMessage() {
        XCTAssertNil(LoginMethodPolicy.linkFailureMessage(for: SocialAuthError.canceled, provider: .google))
    }

    func testCredentialInUseExplainsOtherAccountAndRetry() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.linkFailureMessage(
            for: authError(.credentialAlreadyInUse), provider: .google
        ))
        XCTAssertTrue(message.contains("이미 다른 계정에 연결된 Google 계정"))
        XCTAssertTrue(message.contains("30분"))
    }

    func testEmailInUseExplainsOtherAccountWithoutRetry() throws {
        for code in [AuthErrorCode.emailAlreadyInUse, .accountExistsWithDifferentCredential] {
            let message = try XCTUnwrap(LoginMethodPolicy.linkFailureMessage(
                for: authError(code), provider: .google
            ))
            XCTAssertTrue(message.contains("같은 이메일로 가입된 다른 계정"), "code: \(code.rawValue)")
            XCTAssertFalse(message.contains("30분"), "code: \(code.rawValue)")
        }
    }

    func testRecentLoginRequiredAsksToLogInAgain() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.linkFailureMessage(
            for: authError(.requiresRecentLogin), provider: .apple
        ))
        XCTAssertTrue(message.contains("다시 로그인"))
    }

    func testNetworkErrorAsksToCheckConnection() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.linkFailureMessage(
            for: authError(.networkError), provider: .apple
        ))
        XCTAssertTrue(message.contains("네트워크"))
    }

    func testUnknownErrorShowsGenericProviderMessage() throws {
        let error = NSError(domain: "SomeDomain", code: 1)
        let message = try XCTUnwrap(LoginMethodPolicy.linkFailureMessage(for: error, provider: .apple))
        XCTAssertEqual(message, "Apple 연결에 실패했어요. 잠시 후 다시 시도해 주세요.")
    }

    // MARK: - 해제 실패 안내

    func testCanceledUnlinkShowsNoMessage() {
        XCTAssertNil(LoginMethodPolicy.unlinkFailureMessage(for: SocialAuthError.canceled, provider: .apple))
    }

    func testAlreadyUnlinkedProviderIsExplained() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.unlinkFailureMessage(
            for: authError(.noSuchProvider), provider: .apple
        ))
        XCTAssertTrue(message.contains("이미 연결이 해제된 Apple 계정"))
    }

    func testUnlinkNetworkErrorUsesCommonMessage() throws {
        let message = try XCTUnwrap(LoginMethodPolicy.unlinkFailureMessage(
            for: authError(.networkError), provider: .google
        ))
        XCTAssertTrue(message.contains("네트워크"))
    }

    private func authError(_ code: AuthErrorCode) -> NSError {
        NSError(domain: AuthErrorDomain, code: code.rawValue)
    }
}
