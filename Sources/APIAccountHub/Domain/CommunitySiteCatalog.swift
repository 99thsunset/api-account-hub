import Foundation

enum CommunitySiteCatalog {
    static let sites: [CommunitySite] = [
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000001")!,
            invitationURL: "https://xingchiapi.com/",
            apiBaseURL: "https://api.xingchiapi.com",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "星驰 API"
        ),
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000002")!,
            invitationURL: "https://agentrouter.org/",
            apiBaseURL: "https://agentrouter.org",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "AgentRouter"
        ),
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000003")!,
            invitationURL: "https://apifuli.com/",
            apiBaseURL: "https://apifuli.com/v1",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "APIfuli"
        ),
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000004")!,
            invitationURL: "https://openminds.one/",
            apiBaseURL: "https://openminds.one/v1",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "OpenMinds"
        ),
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000005")!,
            invitationURL: "https://aiapi.52pojie.xyz/sign-up?aff=CYIQ",
            apiBaseURL: "https://aiapi.52pojie.xyz/v1",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "吾爱破解-aiAPI"
        ),
        CommunitySite(
            id: UUID(uuidString: "A7A11000-0000-4000-8000-000000000006")!,
            invitationURL: "https://jarvisai.to/register?aff=U2PFGCFY7TPZ",
            apiBaseURL: "https://jarvisai.to/v1",
            createdAt: Date(timeIntervalSince1970: 0),
            name: "贾维斯公益站"
        )
    ]
}
