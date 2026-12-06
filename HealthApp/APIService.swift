import Foundation

struct NutritionResult: Decodable {
    let name: String
    let calories: Double?
    let fat: Double?
    let protein: Double?
    let carbs: Double?
    let fiber: Double?
    let sugar: Double?

    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }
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

    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }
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
        try await get("health", query: source.map { [URLQueryItem(name: "source", value: $0)] } ?? [])
    }

    static func createHealth(_ newItem: NewHealthItem) async throws -> HealthItem {
        try await send("POST", "health", body: newItem)
    }

    static func updateHealth(_ item: HealthItem, values: NewHealthItem) async throws -> HealthItem {
        try await send("PATCH", "health/\(item.id)", body: values)
    }

    static func deleteHealth(_ item: HealthItem) async throws {
        _ = try await perform("DELETE", "health/\(item.id)")
    }

    static func fetchCalendar(start: String, end: String) async throws -> CalendarWindowDTO {
        try await get("calendar", query: [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end),
        ])
    }

    static func saveCalendar(_ window: CalendarWindowUpdate) async throws {
        try await put("calendar", body: window)
    }

    static func fetchHabitStructure() async throws -> HabitStructureDTO {
        try await get("habits/structure")
    }

    static func saveHabitStructure(_ structure: HabitStructureDTO) async throws {
        try await put("habits/structure", body: structure)
    }

    static func fetchHabitDays(start: String, end: String) async throws -> HabitDaysDTO {
        try await get("habits/days", query: [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end),
        ])
    }

    static func saveHabitDays(_ window: HabitDaysUpdate) async throws {
        try await put("habits/days", body: window)
    }

    static func fetchHabitCategoryStats(name: String, subcategory: String? = nil) async throws -> HabitCategoryStatsDTO {
        var query = [URLQueryItem(name: "name", value: name)]
        if let subcategory {
            query.append(URLQueryItem(name: "subcategory", value: subcategory))
        }
        return try await get("habits/category-stats", query: query)
    }

    static func generateCombo(_ request: ComboGenerateRequest) async throws -> ComboGenerateResponse {
        try await send("POST", "combo/generate", body: request)
    }

    static func editCombo(_ request: ComboEditRequest) async throws -> ComboEditResponse {
        try await send("POST", "combo/edit", body: request)
    }

    static func lookupBarcode(_ code: String) async throws -> BarcodeLookupResult {
        try await get("barcode/\(code)")
    }

    static func estimateNutrition(for items: [ComboItem]) async throws -> [NutritionResult] {
        struct InputItem: Encodable { let name: String; let quantity: String }
        struct RequestBody: Encodable { let items: [InputItem] }
        let body = RequestBody(items: items.map { InputItem(name: $0.name, quantity: $0.quantity) })
        let response: NutritionEstimateResponse = try await send("POST", "nutrition/estimate", body: body)
        return response.items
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

    /// Every endpoint funnels through here: builds the request (JSON headers
    /// plus the client ID), runs it, and turns non-2xx statuses into APIError.
    private static func perform(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> Data {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = query
            url = components.url!
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(clientID, forHTTPHeaderField: "X-Client-ID")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        return data
    }

    private static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try decode(T.self, from: try await perform("GET", path, query: query))
    }

    /// Sends a JSON body and decodes the JSON reply.
    private static func send<T: Decodable>(_ method: String, _ path: String, body: some Encodable) async throws -> T {
        try decode(T.self, from: try await perform(method, path, body: try encoder.encode(body)))
    }

    /// PUT whose response body is ignored (the replace-style save endpoints).
    private static func put(_ path: String, body: some Encodable) async throws {
        _ = try await perform("PUT", path, body: try encoder.encode(body))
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
