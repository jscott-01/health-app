import Foundation

struct ComboItem: Codable, Hashable {
    var name: String
    var quantity: String
    var calories: String
    var fat: String
    var protein: String
    var carbs: String
    var fiber: String

    /// Snapshot of "name|quantity" from when nutrition was last filled in (AI estimate or
    /// manual entry). Not persisted to the backend — used locally so the Estimate button can
    /// skip items whose name/quantity haven't changed since nutrition was last set.
    var nutritionKey: String = ""

    init(name: String, quantity: String = "", calories: String = "", fat: String = "", protein: String = "", carbs: String = "", fiber: String = "", nutritionKey: String = "") {
        self.name = name
        self.quantity = quantity
        self.calories = calories
        self.fat = fat
        self.protein = protein
        self.carbs = carbs
        self.fiber = fiber
        self.nutritionKey = nutritionKey
    }

    enum CodingKeys: String, CodingKey {
        case name, quantity, calories, fat, protein
        case carbs, fiber
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        quantity = try container.decodeIfPresent(String.self, forKey: .quantity) ?? ""
        calories = try container.decodeIfPresent(String.self, forKey: .calories) ?? ""
        fat = try container.decodeIfPresent(String.self, forKey: .fat) ?? ""
        protein = try container.decodeIfPresent(String.self, forKey: .protein) ?? ""
        carbs = try container.decodeIfPresent(String.self, forKey: .carbs) ?? ""
        fiber = try container.decodeIfPresent(String.self, forKey: .fiber) ?? ""
        // Nutrition loaded from the backend is already "filled in" — key it to the
        // decoded name/quantity so Estimate treats it as fresh until either changes.
        let hasNutrition = !(calories.isEmpty && fat.isEmpty && protein.isEmpty && carbs.isEmpty && fiber.isEmpty)
        nutritionKey = hasNutrition ? "\(name)|\(quantity)" : ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(calories, forKey: .calories)
        try container.encode(fat, forKey: .fat)
        try container.encode(protein, forKey: .protein)
        try container.encode(carbs, forKey: .carbs)
        try container.encode(fiber, forKey: .fiber)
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
    var itemDescription: String
    var showNutrition: Bool
    var calories: String
    var fat: String
    var protein: String
    var carbs: String
    var fiber: String
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]
    var tags: [String]
    var source: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, title, category, breakfast, lunch, dinner, snack, staple, calories, fat, protein, instructions, links, tags, source
        case itemDescription = "description"
        case showNutrition = "show_nutrition"
        case carbs, fiber
        case comboItems = "combo_items"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id              = try c.decode(Int.self,    forKey: .id)
        title           = try c.decode(String.self, forKey: .title)
        category        = try c.decode(String.self, forKey: .category)
        breakfast       = try c.decode(Bool.self,   forKey: .breakfast)
        lunch           = try c.decode(Bool.self,   forKey: .lunch)
        dinner          = try c.decode(Bool.self,   forKey: .dinner)
        snack           = try c.decode(Bool.self,   forKey: .snack)
        staple          = (try? c.decodeIfPresent(Bool.self,        forKey: .staple))          ?? false
        itemDescription = (try? c.decodeIfPresent(String.self,      forKey: .itemDescription)) ?? ""
        showNutrition   = (try? c.decodeIfPresent(Bool.self,        forKey: .showNutrition))   ?? false
        calories        = (try? c.decodeIfPresent(String.self,      forKey: .calories))        ?? ""
        fat             = (try? c.decodeIfPresent(String.self,      forKey: .fat))             ?? ""
        protein         = (try? c.decodeIfPresent(String.self,      forKey: .protein))         ?? ""
        carbs           = (try? c.decodeIfPresent(String.self,      forKey: .carbs))        ?? ""
        fiber           = (try? c.decodeIfPresent(String.self,      forKey: .fiber))        ?? ""
        comboItems      = (try? c.decodeIfPresent([ComboItem].self, forKey: .comboItems))      ?? []
        instructions    = (try? c.decodeIfPresent([String].self,    forKey: .instructions))    ?? []
        links           = (try? c.decodeIfPresent([ItemLink].self,  forKey: .links))           ?? []
        tags            = (try? c.decodeIfPresent([String].self,    forKey: .tags))            ?? []
        source          = (try? c.decodeIfPresent(String.self,      forKey: .source))          ?? "user"
        createdAt       = try c.decode(Date.self,   forKey: .createdAt)
    }
}

extension HealthItem {
    /// Raw macro totals: this item's own fields for "Item" category, or the sum of its
    /// combo items for "Combo" category (mirrors the combo detail view's calculation).
    var nutritionTotals: (calories: Double, fat: Double, protein: Double, carbs: Double, fiber: Double) {
        guard category == "Combo" else {
            return (Double(calories) ?? 0, Double(fat) ?? 0, Double(protein) ?? 0, Double(carbs) ?? 0, Double(fiber) ?? 0)
        }
        let cal   = comboItems.compactMap { Double($0.calories) }.reduce(0, +)
        let fat   = comboItems.compactMap { Double($0.fat) }.reduce(0, +)
        let pro   = comboItems.compactMap { Double($0.protein) }.reduce(0, +)
        let carb  = comboItems.compactMap { Double($0.carbs) }.reduce(0, +)
        let fiber = comboItems.compactMap { Double($0.fiber) }.reduce(0, +)
        return (cal, fat, pro, carb, fiber)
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
    var itemDescription: String
    var showNutrition: Bool
    var calories: String
    var fat: String
    var protein: String
    var carbs: String
    var fiber: String
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]
    var tags: [String]
    var source: String

    enum CodingKeys: String, CodingKey {
        case title, category, breakfast, lunch, dinner, snack, staple, calories, fat, protein, instructions, links, tags, source
        case itemDescription = "description"
        case showNutrition = "show_nutrition"
        case carbs, fiber
        case comboItems = "combo_items"
    }
}

extension NewHealthItem {
    /// Carries an existing item's values into a create/update request body.
    init(_ item: HealthItem) {
        self.init(
            title: item.title,
            category: item.category,
            breakfast: item.breakfast,
            lunch: item.lunch,
            dinner: item.dinner,
            snack: item.snack,
            staple: item.staple,
            itemDescription: item.itemDescription,
            showNutrition: item.showNutrition,
            calories: item.calories,
            fat: item.fat,
            protein: item.protein,
            carbs: item.carbs,
            fiber: item.fiber,
            comboItems: item.comboItems,
            instructions: item.instructions,
            links: item.links,
            tags: item.tags,
            source: item.source
        )
    }
}
