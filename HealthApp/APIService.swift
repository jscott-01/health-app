import Foundation

struct NutritionResult: Decodable {
    let name: String
    let calories: String
    let fat: String
    let protein: String
    let carbs: String
}

struct NutritionEstimateResponse: Decodable {
    let items: [NutritionResult]
}

struct ComboGenerateRequest: Encodable {
    let description: String
    let yieldAmount: String
    let imageBase64: String?
    let imageMediaType: String?
    let url: String?

    enum CodingKeys: String, CodingKey {
        case description, url
        case yieldAmount = "yield_amount"
        case imageBase64 = "image_base64"
        case imageMediaType = "image_media_type"
    }
}

struct ComboGenerateResponse: Decodable {
    let title: String
    let comboItems: [ComboItem]
    let instructions: [String]
    let links: [ItemLink]

    enum CodingKeys: String, CodingKey {
        case title, instructions, links
        case comboItems = "combo_items"
    }
}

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
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            var raw = try container.decode(String.self)
            // SQLite stores datetimes without timezone; this backend writes UTC, so append Z
            if raw.range(of: #"Z$|[+\-]\d{2}:\d{2}$"#, options: .regularExpression) == nil {
                raw += "Z"
            }
            // Python serializes microseconds as 6 digits; truncate to 3 for the formatter
            if let range = raw.range(of: #"\.\d{6}"#, options: .regularExpression) {
                raw.replaceSubrange(range, with: String(raw[range].prefix(4)))
            }
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fmt.date(from: raw) { return date }
            fmt.formatOptions = [.withInternetDateTime]
            if let date = fmt.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognized date: \(raw)"
            )
        }
        return d
    }()

    private static let encoder = JSONEncoder()

    static func fetchHealth() async throws -> [HealthItem] {
        let url = baseURL.appendingPathComponent("health")
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response)
        return try decode([HealthItem].self, from: data)
    }

    static func createHealth(_ newItem: NewHealthItem) async throws -> HealthItem {
        var request = jsonRequest(path: "health", method: "POST")
        request.httpBody = try encoder.encode(newItem)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        return try decode(HealthItem.self, from: data)
    }

    static func updateHealth(
        _ item: HealthItem,
        title: String, category: String,
        breakfast: Bool, lunch: Bool, dinner: Bool, snack: Bool,
        staple: Bool, itemDescription: String, showNutrition: Bool,
        calories: String, fat: String, protein: String, carbs: String,
        comboItems: [ComboItem], instructions: [String], links: [ItemLink]
    ) async throws -> HealthItem {
        struct Update: Encodable {
            let title: String; let category: String
            let breakfast: Bool; let lunch: Bool; let dinner: Bool; let snack: Bool
            let staple: Bool; let itemDescription: String; let showNutrition: Bool
            let calories: String; let fat: String; let protein: String; let carbs: String
            let comboItems: [ComboItem]; let instructions: [String]; let links: [ItemLink]
            enum CodingKeys: String, CodingKey {
                case title, category, breakfast, lunch, dinner, snack, staple, calories, fat, protein, instructions, links
                case itemDescription = "description"
                case showNutrition = "show_nutrition"
                case carbs
                case comboItems = "combo_items"
            }
        }
        var request = jsonRequest(path: "health/\(item.id)", method: "PATCH")
        request.httpBody = try encoder.encode(
            Update(title: title, category: category, breakfast: breakfast, lunch: lunch,
                   dinner: dinner, snack: snack, staple: staple, itemDescription: itemDescription,
                   showNutrition: showNutrition, calories: calories, fat: fat, protein: protein,
                   carbs: carbs, comboItems: comboItems, instructions: instructions, links: links)
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        return try decode(HealthItem.self, from: data)
    }

    static func deleteHealth(_ item: HealthItem) async throws {
        let request = jsonRequest(path: "health/\(item.id)", method: "DELETE")
        let (_, response) = try await URLSession.shared.data(for: request)
        try validate(response)
    }

    static func generateCombo(_ request: ComboGenerateRequest) async throws -> ComboGenerateResponse {
        var urlRequest = jsonRequest(path: "combo/generate", method: "POST")
        urlRequest.httpBody = try encoder.encode(request)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        try validate(response)
        return try decode(ComboGenerateResponse.self, from: data)
    }

    static func estimateNutrition(for items: [ComboItem]) async throws -> [NutritionResult] {
        struct InputItem: Encodable { let name: String; let quantity: String }
        struct RequestBody: Encodable { let items: [InputItem] }
        var request = jsonRequest(path: "nutrition/estimate", method: "POST")
        request.httpBody = try encoder.encode(
            RequestBody(items: items.map { InputItem(name: $0.name, quantity: $0.quantity) })
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        return try decode(NutritionEstimateResponse.self, from: data).items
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
