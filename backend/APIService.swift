import Foundation

enum APIError: Error, LocalizedError {
    case badResponse(Int)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code):
            return "Server returned status \(code)."
        case .decoding(let error):
            return "Couldn't read the response: \(error.localizedDescription)"
        }
    }
}

struct APIService {
    // Simulator reaches your Mac at 127.0.0.1.
    // On a REAL device, use your Mac's LAN IP, e.g. http://192.168.1.20:8000
    static let baseURL = URL(string: "http://127.0.0.1:8000")!

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        // Handle ISO-8601 with and without fractional seconds.
        d.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fmt.date(from: raw) { return date }
            fmt.formatOptions = [.withInternetDateTime]
            if let date = fmt.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(
                in: try decoder.singleValueContainer(),
                debugDescription: "Unrecognized date: \(raw)"
            )
        }
        return d
    }()

    private static let encoder = JSONEncoder()

    static func fetchHealths() async throws -> [HealthItem] {
        let url = baseURL.appendingPathComponent("healths")
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response)
        return try decode([HealthItem].self, from: data)
    }

    static func createHealth(_ newHealth: NewHealthItem) async throws -> HealthItem {
        var request = jsonRequest(path: "healths", method: "POST")
        request.httpBody = try encoder.encode(newHealth)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        return try decode(HealthItem.self, from: data)
    }

    static func setDone(_ health: HealthItem, isDone: Bool) async throws -> HealthItem {
        var request = jsonRequest(path: "healths/\(health.id)", method: "PATCH")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["is_done": isDone])
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        return try decode(HealthItem.self, from: data)
    }

    static func deleteHealth(_ health: HealthItem) async throws {
        let request = jsonRequest(path: "healths/\(health.id)", method: "DELETE")
        let (_, response) = try await URLSession.shared.data(for: request)
        try validate(response)
    }

    // MARK: - Helpers

    private static func jsonRequest(path: String, method: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.badResponse(-1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.badResponse(http.statusCode)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }
}
