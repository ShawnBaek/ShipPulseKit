#if os(iOS)
import AdServices
import Foundation

enum AttributionClient {
    static func lookup() async throws -> AppleAttribution {
        let token = try AAAttribution.attributionToken()
        var request = URLRequest(url: URL(string: "https://api-adservices.apple.com/api/v1/")!)
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(token.utf8)
        for attempt in 1...3 {
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                let result = try JSONDecoder().decode(AppleAttribution.self, from: data)
                guard !result.isTestPayload, !result.attribution || result.campaignId != nil else {
                    throw URLError(.cannotParseResponse)
                }
                return result
            case 404 where attempt < 3:
                try await Task.sleep(for: .seconds(5))
            default:
                throw URLError(.badServerResponse)
            }
        }
        throw URLError(.resourceUnavailable)
    }
}
#endif
