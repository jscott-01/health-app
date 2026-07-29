import Foundation

struct NutritionResult: Decodable {
    let name: String
    let calories: Double?
    let fat: Double?
    let protein: Double?
    let carbs: Double?
    let fiber: Double?
    let sugar: Double?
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

struct ComboEditRequest: Encodable {
    let comboItems: [ComboItem]
    let instructions: [String]
    let editInstruction: String

    enum CodingKeys: String, CodingKey {
        case instructions
        case comboItems = "combo_items"
        case editInstruction = "edit_instruction"
    }
}

struct ComboEditResponse: Decodable {
    let comboItems: [ComboItem]
    let instructions: [String]

    enum CodingKeys: String, CodingKey {
        case instructions
        case comboItems = "combo_items"
    }
}

/// One stored meal slot. Dates are "yyyy-MM-dd" and times "HH:mm" strings —
/// the calendar is a local-day grid, so wall-clock strings avoid the SQLite
/// timezone round-trip problem the custom date decoder exists to patch.
struct CalendarSlotDTO: Codable {
    let date: String
    let slotIndex: Int
    let time: String?
    let foods: [Int: Double]

    enum CodingKeys: String, CodingKey {
        case date, time, foods
        case slotIndex = "slot_index"
    }
}

struct CalendarDayCountDTO: Codable {
    let date: String
    let slotCount: Int

    enum CodingKeys: String, CodingKey {
        case date
        case slotCount = "slot_count"
    }
}

struct CalendarWindowDTO: Decodable {
    let slots: [CalendarSlotDTO]
    let dayCounts: [CalendarDayCountDTO]

    enum CodingKeys: String, CodingKey {
        case slots
        case dayCounts = "day_counts"
    }
}

/// Body for PUT /calendar: the server replaces everything in [start, end)
/// with these rows.
struct CalendarWindowUpdate: Encodable {
    let start: String
    let end: String
    let slots: [CalendarSlotDTO]
    let dayCounts: [CalendarDayCountDTO]

    enum CodingKeys: String, CodingKey {
        case start, end, slots
        case dayCounts = "day_counts"
    }
}

// ── Habits ────────────────────────────────────────────────────────────────────
// Same date conventions as the calendar DTOs: days are "yyyy-MM-dd" strings,
// schedule arrays are Monday-first with exactly 7 entries.

struct HabitCategoryDTO: Codable {
    let name: String
    let subcategories: [String]
    let collapsed: Bool
    let color: String?
    let schedule: [String]?
    let scheduleEffectiveFrom: String?

    enum CodingKeys: String, CodingKey {
        case name, subcategories, collapsed, color, schedule
        case scheduleEffectiveFrom = "schedule_effective_from"
    }
}

/// GET/PUT /habits/structure: the user's categories, wholesale, in display
/// order.
struct HabitStructureDTO: Codable {
    let categories: [HabitCategoryDTO]
}

struct HabitCheckDTO: Codable {
    let date: String
    let category: String
    let subcategory: String
}

struct HabitNoteDTO: Codable {
    let date: String
    let category: String
    let text: String
}

struct HabitDaysDTO: Decodable {
    let checks: [HabitCheckDTO]
    let notes: [HabitNoteDTO]
}

/// Body for PUT /habits/days: the server replaces everything in [start, end)
/// with these rows, like PUT /calendar.
struct HabitDaysUpdate: Encodable {
    let start: String
    let end: String
    let checks: [HabitCheckDTO]
    let notes: [HabitNoteDTO]
}

/// How many stored rows a category's deletion would affect, across all
/// dates — shown in the delete confirmation.
struct HabitCategoryStatsDTO: Decodable {
    let checks: Int
    let notes: Int
}

struct BarcodeLookupResult: Decodable {
    let title: String
    let calories: Double?
    let fat: Double?
    let protein: Double?
    let carbs: Double?
    let fiber: Double?
    let sugar: Double?
    let serving: String
}

enum APIError: Error, LocalizedError {
    case badResponse(Int, message: String?)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code, let message):
            if let message, !message.isEmpty {
                return message
            }
            return "Server returned status \(code)."
        case .decoding(let error):
            return "Couldn't read the response: \(error.localizedDescription)"
        }
    }
}

private struct APIErrorDetail: Decodable {
    let detail: String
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

    static func fetchHealth(source: String? = nil) async throws -> [HealthItem] {
        var url = baseURL.appendingPathComponent("health")
        if let source {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "source", value: source)]
            url = components.url!
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response, data: data)
        return try decode([HealthItem].self, from: data)
    }

    static func createHealth(_ newItem: NewHealthItem) async throws -> HealthItem {
        var request = jsonRequest(path: "health", method: "POST")
        request.httpBody = try encoder.encode(newItem)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        return try decode(HealthItem.self, from: data)
    }

    static func updateHealth(_ item: HealthItem, values: NewHealthItem) async throws -> HealthItem {
        var request = jsonRequest(path: "health/\(item.id)", method: "PATCH")
        request.httpBody = try encoder.encode(values)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        return try decode(HealthItem.self, from: data)
    }

    static func deleteHealth(_ item: HealthItem) async throws {
        let request = jsonRequest(path: "health/\(item.id)", method: "DELETE")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
    }

    static func fetchCalendar(start: String, end: String) async throws -> CalendarWindowDTO {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("calendar"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end),
        ]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        try validate(response, data: data)
        return try decode(CalendarWindowDTO.self, from: data)
    }

    static func saveCalendar(_ window: CalendarWindowUpdate) async throws {
        var request = jsonRequest(path: "calendar", method: "PUT")
        request.httpBody = try encoder.encode(window)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
    }

    static func fetchHabitStructure() async throws -> HabitStructureDTO {
        let url = baseURL.appendingPathComponent("habits/structure")
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response, data: data)
        return try decode(HabitStructureDTO.self, from: data)
    }

    static func saveHabitStructure(_ structure: HabitStructureDTO) async throws {
        var request = jsonRequest(path: "habits/structure", method: "PUT")
        request.httpBody = try encoder.encode(structure)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
    }

    static func fetchHabitDays(start: String, end: String) async throws -> HabitDaysDTO {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("habits/days"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end),
        ]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        try validate(response, data: data)
        return try decode(HabitDaysDTO.self, from: data)
    }

    static func saveHabitDays(_ window: HabitDaysUpdate) async throws {
        var request = jsonRequest(path: "habits/days", method: "PUT")
        request.httpBody = try encoder.encode(window)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
    }

    static func fetchHabitCategoryStats(name: String, subcategory: String? = nil) async throws -> HabitCategoryStatsDTO {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("habits/category-stats"),
            resolvingAgainstBaseURL: false
        )!
        var queryItems = [URLQueryItem(name: "name", value: name)]
        if let subcategory {
            queryItems.append(URLQueryItem(name: "subcategory", value: subcategory))
        }
        components.queryItems = queryItems
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        try validate(response, data: data)
        return try decode(HabitCategoryStatsDTO.self, from: data)
    }

    static func generateCombo(_ request: ComboGenerateRequest) async throws -> ComboGenerateResponse {
        var urlRequest = jsonRequest(path: "combo/generate", method: "POST")
        urlRequest.httpBody = try encoder.encode(request)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        try validate(response, data: data)
        return try decode(ComboGenerateResponse.self, from: data)
    }

    static func editCombo(_ request: ComboEditRequest) async throws -> ComboEditResponse {
        var urlRequest = jsonRequest(path: "combo/edit", method: "POST")
        urlRequest.httpBody = try encoder.encode(request)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        try validate(response, data: data)
        return try decode(ComboEditResponse.self, from: data)
    }

    static func lookupBarcode(_ code: String) async throws -> BarcodeLookupResult {
        let request = jsonRequest(path: "barcode/\(code)", method: "GET")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        return try decode(BarcodeLookupResult.self, from: data)
    }

    static func estimateNutrition(for items: [ComboItem]) async throws -> [NutritionResult] {
        struct InputItem: Encodable { let name: String; let quantity: String }
        struct RequestBody: Encodable { let items: [InputItem] }
        var request = jsonRequest(path: "nutrition/estimate", method: "POST")
        request.httpBody = try encoder.encode(
            RequestBody(items: items.map { InputItem(name: $0.name, quantity: $0.quantity) })
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        return try decode(NutritionEstimateResponse.self, from: data).items
    }

    // MARK: - Helpers

    /// Stable per-install identifier, sent so the backend can rate-limit AI
    /// usage per client rather than globally. Becomes a real user ID if
    /// accounts ever exist.
    private static let clientID: String = {
        let key = "apiClientID"
        if let existing = UserDefaults.standard.string(forKey: key) {
            return existing
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    private static func jsonRequest(path: String, method: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(clientID, forHTTPHeaderField: "X-Client-ID")
        return request
    }

    private static func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.badResponse(-1, message: nil)
        }
        guard (200...299).contains(http.statusCode) else {
            let message = try? JSONDecoder().decode(APIErrorDetail.self, from: data).detail
            throw APIError.badResponse(http.statusCode, message: message)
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
