import Foundation

struct ComboItem: Codable, Hashable {
    var name: String
    var quantity: String
    var calories: Double?
    var fat: Double?
    var protein: Double?
    var carbs: Double?
    var fiber: Double?
    var sugar: Double?

    init(name: String, quantity: String = "", calories: Double? = nil, fat: Double? = nil, protein: Double? = nil, carbs: Double? = nil, fiber: Double? = nil, sugar: Double? = nil) {
        self.name = name
        self.quantity = quantity
        self.calories = calories
        self.fat = fat
        self.protein = protein
        self.carbs = carbs
        self.fiber = fiber
        self.sugar = sugar
    }

    enum CodingKeys: String, CodingKey {
        case name, quantity, calories, fat, protein
        case carbs, fiber, sugar
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        quantity = try container.decodeIfPresent(String.self, forKey: .quantity) ?? ""
        calories = try? container.decodeNutrition(forKey: .calories)
        fat = try? container.decodeNutrition(forKey: .fat)
        protein = try? container.decodeNutrition(forKey: .protein)
        carbs = try? container.decodeNutrition(forKey: .carbs)
        fiber = try? container.decodeNutrition(forKey: .fiber)
        sugar = try? container.decodeNutrition(forKey: .sugar)
    }

    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }
}

struct ItemLink: Codable, Hashable {
    var title: String
    var url: String

    init(title: String = "", url: String = "") {
        self.title = title
        self.url = url
    }

    /// Where tapping the link goes. A link typed without a scheme
    /// ("recipes.com/soup") gets https://, like the server's `normalize_url`;
    /// without one there is nothing to open. Applied here rather than on save
    /// so links already stored that way work too.
    var destination: URL? {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains("://") { return URL(string: text) }
        return URL(string: "https://" + (text.hasPrefix("//") ? String(text.dropFirst(2)) : text))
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
    var calories: Double?
    var fat: Double?
    var protein: Double?
    var carbs: Double?
    var fiber: Double?
    var sugar: Double?
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]
    var tags: [String]
    var source: String
    /// True for a food that was deleted while a meal still held it: gone
    /// from the food list, but kept so those meals can still show it.
    var archived: Bool
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, title, category, breakfast, lunch, dinner, snack, staple, calories, fat, protein, instructions, links, tags, source, archived
        case itemDescription = "description"
        case showNutrition = "show_nutrition"
        case carbs, fiber, sugar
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
        calories        = try? c.decodeNutrition(forKey: .calories)
        fat             = try? c.decodeNutrition(forKey: .fat)
        protein         = try? c.decodeNutrition(forKey: .protein)
        carbs           = try? c.decodeNutrition(forKey: .carbs)
        fiber           = try? c.decodeNutrition(forKey: .fiber)
        sugar           = try? c.decodeNutrition(forKey: .sugar)
        comboItems      = (try? c.decodeIfPresent([ComboItem].self, forKey: .comboItems))      ?? []
        instructions    = (try? c.decodeIfPresent([String].self,    forKey: .instructions))    ?? []
        links           = (try? c.decodeIfPresent([ItemLink].self,  forKey: .links))           ?? []
        tags            = (try? c.decodeIfPresent([String].self,    forKey: .tags))            ?? []
        source          = (try? c.decodeIfPresent(String.self,      forKey: .source))          ?? "user"
        archived        = (try? c.decodeIfPresent(Bool.self,        forKey: .archived))        ?? false
        createdAt       = try c.decode(Date.self,   forKey: .createdAt)
    }
}

extension HealthItem {
    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }

    /// Raw macro totals: this item's own fields for "Item" category, or the sum of its
    /// combo items for "Combo" category (mirrors the combo detail view's calculation).
    var nutritionTotals: (calories: Double, fat: Double, protein: Double, carbs: Double, fiber: Double, sugar: Double) {
        guard category == "Combo" else {
            return (calories ?? 0, fat ?? 0, protein ?? 0, carbs ?? 0, fiber ?? 0, sugar ?? 0)
        }
        let cal   = comboItems.compactMap(\.calories).reduce(0, +)
        let fat   = comboItems.compactMap(\.fat).reduce(0, +)
        let pro   = comboItems.compactMap(\.protein).reduce(0, +)
        let carb  = comboItems.compactMap(\.carbs).reduce(0, +)
        let fiber = comboItems.compactMap(\.fiber).reduce(0, +)
        let sugar = comboItems.compactMap(\.sugar).reduce(0, +)
        return (cal, fat, pro, carb, fiber, sugar)
    }

    /// What a food-list row previews: an item's own nutrition, or a combo's
    /// summed ingredients (per serving, unknown where nothing adds up, and
    /// empty when the combo's nutrition is switched off) — the same figures
    /// the combo's detail sheet shows.
    var previewNutrition: Nutrition {
        guard category == "Combo" else { return nutrition }
        let totals = nutritionTotals
        let shown = showNutrition
        func known(_ value: Double) -> Double? { shown && value > 0 ? value : nil }
        return Nutrition(
            calories: known(totals.calories),
            fat: known(totals.fat),
            protein: known(totals.protein),
            carbs: known(totals.carbs),
            fiber: known(totals.fiber),
            sugar: known(totals.sugar)
        )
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
    var calories: Double?
    var fat: Double?
    var protein: Double?
    var carbs: Double?
    var fiber: Double?
    var sugar: Double?
    var comboItems: [ComboItem]
    var instructions: [String]
    var links: [ItemLink]
    var tags: [String]
    var source: String

    enum CodingKeys: String, CodingKey {
        case title, category, breakfast, lunch, dinner, snack, staple, calories, fat, protein, instructions, links, tags, source
        case itemDescription = "description"
        case showNutrition = "show_nutrition"
        case carbs, fiber, sugar
        case comboItems = "combo_items"
    }

    /// Custom encode so nil nutrition values are sent as explicit JSON nulls.
    /// PATCH /health only applies fields present in the body, so omitting the
    /// key (Codable's default for nil) would make clearing a value impossible.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(category, forKey: .category)
        try c.encode(breakfast, forKey: .breakfast)
        try c.encode(lunch, forKey: .lunch)
        try c.encode(dinner, forKey: .dinner)
        try c.encode(snack, forKey: .snack)
        try c.encode(staple, forKey: .staple)
        try c.encode(itemDescription, forKey: .itemDescription)
        try c.encode(showNutrition, forKey: .showNutrition)
        try c.encode(calories, forKey: .calories)
        try c.encode(fat, forKey: .fat)
        try c.encode(protein, forKey: .protein)
        try c.encode(carbs, forKey: .carbs)
        try c.encode(fiber, forKey: .fiber)
        try c.encode(sugar, forKey: .sugar)
        try c.encode(comboItems, forKey: .comboItems)
        try c.encode(instructions, forKey: .instructions)
        try c.encode(links, forKey: .links)
        try c.encode(tags, forKey: .tags)
        try c.encode(source, forKey: .source)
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
            sugar: item.sugar,
            comboItems: item.comboItems,
            instructions: item.instructions,
            links: item.links,
            tags: item.tags,
            source: item.source
        )
    }
}
