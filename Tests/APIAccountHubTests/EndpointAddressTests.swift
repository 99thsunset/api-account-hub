import XCTest
@testable import APIAccountHub

final class EndpointAddressTests: XCTestCase {
    func testModelsURLAppendsToVersionPath() throws {
        let url = try EndpointAddress.modelsURL(for: "https://relay.example.com/v1/")

        XCTAssertEqual(url.absoluteString, "https://relay.example.com/v1/models")
    }

    func testModelsURLUsesRootPathWhenBaseHasNoPath() throws {
        let url = try EndpointAddress.modelsURL(for: "https://relay.example.com")

        XCTAssertEqual(url.absoluteString, "https://relay.example.com/models")
    }

    func testBaseURLRejectsEmbeddedCredentialsAndQueryParameters() {
        XCTAssertThrowsError(try EndpointAddress.normalizedBaseURL("https://user:pass@relay.example.com/v1"))
        XCTAssertThrowsError(try EndpointAddress.normalizedBaseURL("https://relay.example.com/v1?key=secret"))
    }

    func testWebsiteURLIsNormalizedIndependently() throws {
        XCTAssertEqual(
            try EndpointAddress.normalizedWebsiteURL(" https://portal.example.com/ "),
            "https://portal.example.com"
        )
        XCTAssertNil(try EndpointAddress.normalizedWebsiteURL("  "))
    }

    func testNormalizedOriginIgnoresPathsAndDefaultPorts() throws {
        XCTAssertEqual(
            try EndpointAddress.normalizedOrigin("HTTPS://Portal.Example.com:443/login"),
            "https://portal.example.com"
        )
        XCTAssertEqual(
            try EndpointAddress.normalizedOrigin("http://portal.example.com:8080/"),
            "http://portal.example.com:8080"
        )
        XCTAssertEqual(
            try EndpointAddress.normalizedOrigin("http://[::1]:8080/login"),
            "http://[::1]:8080"
        )
    }

    func testWebsiteURLRejectsEmbeddedCredentialsAndQueryParameters() {
        XCTAssertThrowsError(try EndpointAddress.normalizedWebsiteURL("https://user:pass@example.com"))
        XCTAssertThrowsError(try EndpointAddress.normalizedWebsiteURL("https://example.com/?token=secret"))
    }

    func testInvitationURLPreservesInvitePathAndQueryButRejectsCredentials() throws {
        XCTAssertEqual(
            try EndpointAddress.normalizedInvitationURL(" HTTPS://Invite.Example.com/join?code=abc#claim "),
            "https://invite.example.com/join?code=abc#claim"
        )
        XCTAssertThrowsError(try EndpointAddress.normalizedInvitationURL("https://user:pass@example.com/invite"))
        XCTAssertThrowsError(try EndpointAddress.normalizedInvitationURL("ftp://example.com/invite"))
    }

    func testPortalSyncEndpointsMustStayOnTheWebsiteOrigin() throws {
        XCTAssertEqual(try EndpointAddress.normalizedPortalEndpoint(" /api/user/self "), "/api/user/self")
        XCTAssertEqual(try EndpointAddress.normalizedPortalEndpoint("api/tokens"), "api/tokens")
        XCTAssertEqual(try EndpointAddress.normalizedPortalEndpoint(""), "")
        XCTAssertThrowsError(try EndpointAddress.normalizedPortalEndpoint("https://other.example/api"))
        XCTAssertThrowsError(try EndpointAddress.normalizedPortalEndpoint("//other.example/api"))
    }

    func testPortalSyncClassifierFindsBalanceFieldsOnGenericAPIPaths() {
        let categories = PortalSyncPathClassifier.categories(
            for: "/api/overview",
            body: #"{"success":true,"data":{"remain_quota":12000}}"#
        )

        XCTAssertTrue(categories.contains("balance"))
    }

    func testPortalSyncClassifierFindsStructuredBalanceValues() {
        let categories = PortalSyncPathClassifier.categories(
            for: "/api/overview",
            body: #"{"data":{"balance":{"amount":"12.50","currency":"USD"}}}"#
        )

        XCTAssertTrue(categories.contains("balance"))
    }

    func testPortalSyncClassifierAllowsBalanceFromCurrentUserAuthProfile() {
        let profile = PortalSyncPathClassifier.categories(
            for: "/api/v1/auth/me",
            body: #"{"code":200,"data":{"balance":12.5}}"#
        )
        let profileWithoutBalance = PortalSyncPathClassifier.categories(
            for: "/api/v1/auth/me",
            body: #"{"code":200,"data":{"username":"demo"}}"#
        )
        let login = PortalSyncPathClassifier.categories(
            for: "/api/v1/auth/login",
            body: #"{"code":200,"data":{"balance":12.5}}"#
        )
        let nestedOAuthProfile = PortalSyncPathClassifier.categories(
            for: "/api/v1/oauth/auth/me",
            body: #"{"code":200,"data":{"balance":12.5}}"#
        )

        XCTAssertTrue(profile.contains("balance"))
        XCTAssertTrue(profileWithoutBalance.isEmpty)
        XCTAssertTrue(login.isEmpty)
        XCTAssertTrue(nestedOAuthProfile.isEmpty)
    }

    func testAutomaticBalanceParsesCurrentUserProfileResponse() throws {
        let response = try JSONSerialization.jsonObject(
            with: Data(#"{"code":200,"data":{"balance":42.75,"frozen_balance":0}}"#.utf8)
        )

        XCTAssertEqual(PortalSyncService.automaticBalance(response)?.value, "42.75")
    }

    @MainActor
    func testSub2APIKeyAndModelPlazaResponsesAreParsedAcrossAllGroups() throws {
        let keyResponse = try JSONSerialization.jsonObject(with: Data(#"""
        {
            "code": 0,
            "data": {
                "items": [{"id": 1, "name": "第一把 Key", "key": "sub2api-secret"}],
                "total": 1,
                "page": 1,
                "page_size": 100
            }
        }
        """#.utf8))
        let incompleteKeyResponse = try JSONSerialization.jsonObject(with: Data(#"""
        {
            "code": 0,
            "data": {
                "items": [{"id": 1, "name": "第一把 Key", "key": "sub2api-secret"}],
                "total": 101,
                "page": 1,
                "page_size": 100
            }
        }
        """#.utf8))
        let modelResponse = try JSONSerialization.jsonObject(with: Data(#"""
        {
            "success": true,
            "data": {
                "groups": [
                    {"models": [{"name": "model-a"}, {"name": "model-b"}]},
                    {"models": [{"name": "model-c"}]}
                ]
            }
        }
        """#.utf8))

        XCTAssertEqual(PortalSyncService.automaticKeys(keyResponse)?.map(\.secret), ["sub2api-secret"])
        XCTAssertNil(PortalSyncService.automaticKeys(incompleteKeyResponse))
        XCTAssertEqual(PortalSyncService.automaticModels(modelResponse), ["model-a", "model-b", "model-c"])
        XCTAssertEqual(
            PortalSyncService.diagnosis(
                paths: ["/api/v1/user/profile", "/api/v1/keys"],
                payload: PortalSyncPayload(keys: [], balance: SyncedBalance(value: "0"))
            ).interfaceProfile,
            "检测到 Sub2API 接口特征"
        )
    }

    func testPortalSyncClassifierIgnoresUnrelatedAndAuthenticationResponses() {
        let unrelated = PortalSyncPathClassifier.categories(
            for: "/api/overview",
            body: #"{"success":true,"data":{"user_name":"demo"}}"#
        )
        let authentication = PortalSyncPathClassifier.categories(
            for: "/api/login",
            body: #"{"success":true,"data":{"balance":100}}"#
        )
        let keyQuota = PortalSyncPathClassifier.categories(
            for: "/api/keys",
            body: #"{"success":true,"data":{"quota":100}}"#
        )

        XCTAssertTrue(unrelated.isEmpty)
        XCTAssertTrue(authentication.isEmpty)
        XCTAssertTrue(keyQuota.contains("keys"))
        XCTAssertFalse(keyQuota.contains("balance"))
    }
}
