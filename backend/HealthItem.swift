import Foundation

// Named `HealthItem` rather than `Health` so it doesn't collide with
// Swift Concurrency's `Health { ... }` type used throughout the views.
struct HealthItem: Identifiable, Codable, Hashable {
    let id: Int
    var title: String
    var isDone: Bool
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case isDone = "is_done"
        case createdAt = "created_at"
    }
}

// Payload sent when creating a new health.
struct NewHealthItem: Codable {
    var title: String
    var isDone: Bool = false

    enum CodingKeys: String, CodingKey {
        case title
        case isDone = "is_done"
    }
}
