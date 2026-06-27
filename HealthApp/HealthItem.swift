import Foundation

struct ComboItem: Codable, Hashable {
    var name: String
    var quantity: String

    init(name: String, quantity: String = "") {
        self.name = name
        self.quantity = quantity
    }
}

struct ItemLink: Codable, Hashable {
    var title: String
    var url: String

    init(title: String = "", url: String = "") {
        self.title = title
        self.url = url
    }
}

struct HealthItem: Identifiable, Codable, Hashable {
    let id: Int
    var title: String
    var category: String
    var breakfast: Bool
    var lunch: Bool
    var dinner: Bool
    var snack: Bool
    var staple: Bool
    var showQuantity: Bool
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, title, category, breakfast, lunch, dinner, snack, staple, instructions, links
        case showQuantity = "show_quantity"
        case comboItems = "combo_items"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id           = try c.decode(Int.self,    forKey: .id)
        title        = try c.decode(String.self, forKey: .title)
        category     = try c.decode(String.self, forKey: .category)
        breakfast    = try c.decode(Bool.self,   forKey: .breakfast)
        lunch        = try c.decode(Bool.self,   forKey: .lunch)
        dinner       = try c.decode(Bool.self,   forKey: .dinner)
        snack        = try c.decode(Bool.self,   forKey: .snack)
        staple       = (try? c.decodeIfPresent(Bool.self,        forKey: .staple))       ?? false
        showQuantity = (try? c.decodeIfPresent(Bool.self,        forKey: .showQuantity)) ?? false
        comboItems   = (try? c.decodeIfPresent([ComboItem].self, forKey: .comboItems))   ?? []
        instructions = (try? c.decodeIfPresent([String].self,    forKey: .instructions)) ?? []
        links        = (try? c.decodeIfPresent([ItemLink].self,  forKey: .links))        ?? []
        createdAt    = try c.decode(Date.self,   forKey: .createdAt)
    }
}

struct NewHealthItem: Codable {
    var title: String
    var category: String
    var breakfast: Bool
    var lunch: Bool
    var dinner: Bool
    var snack: Bool
    var staple: Bool
    var showQuantity: Bool
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]

    enum CodingKeys: String, CodingKey {
        case title, category, breakfast, lunch, dinner, snack, staple, instructions, links
        case showQuantity = "show_quantity"
        case comboItems = "combo_items"
    }
}
