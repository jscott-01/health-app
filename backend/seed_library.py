"""Seeds a small curated recipe library (source="library") into health.db.

Run with: python seed_library.py
Safe to re-run — adds missing titles, and refreshes combo_items on existing
library rows so ingredient/nutrition edits here propagate. (Library rows are
read-only in the app; Discover saves create source="user" copies.)
"""

from sqlmodel import Session, select

from database import engine, init_db
from models import Health

LIBRARY_RECIPES = [
    dict(
        title="Mediterranean Chickpea Salad",
        category="Combo",
        lunch=True,
        show_nutrition=True,
        tags=["mediterranean", "vegetarian", "vegan", "quick"],
        combo_items=[
            dict(name="Chickpeas", quantity="1 cup", calories=210, fat=3, protein=11, carbs=35, fiber=10, sugar=6),
            dict(name="Cucumber, diced", quantity="1 cup", calories=16, fat=0, protein=1, carbs=4, fiber=1, sugar=2),
            dict(name="Cherry tomatoes", quantity="1 cup", calories=27, fat=0, protein=1, carbs=6, fiber=2, sugar=4),
            dict(name="Red onion", quantity="1/4 cup", calories=16, fat=0, protein=0, carbs=4, fiber=1, sugar=2),
            dict(name="Feta cheese", quantity="1/4 cup", calories=100, fat=8, protein=5, carbs=2, fiber=0, sugar=2),
            dict(name="Kalamata olives", quantity="10", calories=40, fat=4, protein=0, carbs=2, fiber=1, sugar=0),
            dict(name="Olive oil", quantity="2 tbsp", calories=240, fat=28, protein=0, carbs=0, fiber=0, sugar=0),
            dict(name="Lemon juice", quantity="1 tbsp", calories=4, fat=0, protein=0, carbs=1, fiber=0, sugar=0),
        ],
        instructions=[
            "Drain and rinse the chickpeas.",
            "Combine chickpeas, cucumber, tomatoes, onion, feta, and olives in a large bowl.",
            "Whisk olive oil and lemon juice, season with salt and pepper, and toss to coat.",
        ],
    ),
    dict(
        title="Greek Chicken Bowl",
        category="Combo",
        lunch=True,
        dinner=True,
        show_nutrition=True,
        tags=["mediterranean", "high-protein"],
        combo_items=[
            dict(name="Grilled chicken breast", quantity="6 oz", calories=280, fat=6, protein=53, carbs=0, fiber=0, sugar=0),
            dict(name="Brown rice, cooked", quantity="1 cup", calories=216, fat=2, protein=5, carbs=45, fiber=4, sugar=1),
            dict(name="Cucumber tomato salad", quantity="1 cup", calories=40, fat=0, protein=2, carbs=8, fiber=2, sugar=4),
            dict(name="Tzatziki", quantity="1/4 cup", calories=70, fat=5, protein=3, carbs=3, fiber=0, sugar=2),
            dict(name="Olive oil", quantity="1 tbsp", calories=120, fat=14, protein=0, carbs=0, fiber=0, sugar=0),
        ],
        instructions=[
            "Season and grill the chicken breast until cooked through, then slice.",
            "Layer rice, cucumber tomato salad, and sliced chicken in a bowl.",
            "Top with tzatziki and a drizzle of olive oil.",
        ],
    ),
    dict(
        title="Keto Zucchini Lasagna",
        category="Combo",
        dinner=True,
        show_nutrition=True,
        tags=["keto", "vegetarian", "low-carb"],
        combo_items=[
            dict(name="Zucchini, sliced thin", quantity="2 large", calories=66, fat=1, protein=5, carbs=12, fiber=4, sugar=8),
            dict(name="Ricotta cheese", quantity="1 cup", calories=428, fat=32, protein=28, carbs=8, fiber=0, sugar=1),
            dict(name="Mozzarella, shredded", quantity="1 cup", calories=336, fat=24, protein=24, carbs=4, fiber=0, sugar=1),
            dict(name="Marinara sauce, no sugar added", quantity="1 cup", calories=90, fat=4, protein=2, carbs=12, fiber=4, sugar=8),
            dict(name="Parmesan", quantity="1/4 cup", calories=110, fat=7, protein=10, carbs=1, fiber=0, sugar=0),
        ],
        instructions=[
            "Salt zucchini slices and let sit 10 minutes, then pat dry.",
            "Layer zucchini, ricotta, marinara, and mozzarella in a baking dish, repeating layers.",
            "Top with parmesan and bake at 375°F for 35-40 minutes until bubbling.",
        ],
    ),
    dict(
        title="Keto Bacon-Wrapped Chicken",
        category="Combo",
        dinner=True,
        show_nutrition=True,
        tags=["keto", "high-protein", "low-carb"],
        combo_items=[
            dict(name="Chicken thighs", quantity="4 (6 oz each)", calories=720, fat=48, protein=68, carbs=0, fiber=0, sugar=0),
            dict(name="Bacon", quantity="8 slices", calories=280, fat=22, protein=16, carbs=0, fiber=0, sugar=0),
            dict(name="Garlic powder", quantity="1 tsp", calories=10, fat=0, protein=0, carbs=2, fiber=0, sugar=0),
            dict(name="Olive oil", quantity="1 tbsp", calories=120, fat=14, protein=0, carbs=0, fiber=0, sugar=0),
        ],
        instructions=[
            "Season chicken thighs with garlic powder, salt, and pepper.",
            "Wrap each thigh with two slices of bacon and secure with a toothpick.",
            "Sear in olive oil, then bake at 400°F for 20-25 minutes until bacon is crisp and chicken is cooked through.",
        ],
    ),
    dict(
        title="Avocado Egg Breakfast Bowl",
        category="Combo",
        breakfast=True,
        show_nutrition=True,
        tags=["keto", "vegetarian", "quick"],
        combo_items=[
            dict(name="Avocado", quantity="1 whole", calories=240, fat=22, protein=3, carbs=13, fiber=10, sugar=1),
            dict(name="Eggs, fried", quantity="2 large", calories=180, fat=14, protein=12, carbs=1, fiber=0, sugar=0),
            dict(name="Cherry tomatoes", quantity="1/2 cup", calories=14, fat=0, protein=1, carbs=3, fiber=1, sugar=2),
        ],
        instructions=[
            "Halve and pit the avocado, scoop into a bowl.",
            "Fry the eggs to your liking and place on top of the avocado.",
            "Add cherry tomatoes and season with salt and pepper.",
        ],
    ),
    dict(
        title="Overnight Oats with Berries",
        category="Combo",
        breakfast=True,
        show_nutrition=True,
        tags=["vegetarian", "quick"],
        combo_items=[
            dict(name="Rolled oats", quantity="1/2 cup", calories=150, fat=3, protein=5, carbs=27, fiber=4, sugar=1),
            dict(name="Greek yogurt", quantity="1/2 cup", calories=70, fat=0, protein=12, carbs=6, fiber=0, sugar=4),
            dict(name="Milk", quantity="1/2 cup", calories=60, fat=2, protein=4, carbs=6, fiber=0, sugar=6),
            dict(name="Mixed berries", quantity="1/2 cup", calories=40, fat=0, protein=1, carbs=10, fiber=3, sugar=5),
            dict(name="Honey", quantity="1 tbsp", calories=64, fat=0, protein=0, carbs=17, fiber=0, sugar=17),
            dict(name="Chia seeds", quantity="1 tbsp", calories=60, fat=4, protein=2, carbs=5, fiber=4, sugar=0),
        ],
        instructions=[
            "Combine oats, yogurt, milk, honey, and chia seeds in a jar and stir well.",
            "Refrigerate overnight (at least 6 hours).",
            "Top with mixed berries before eating.",
        ],
    ),
    dict(
        title="Vegan Lentil Curry",
        category="Combo",
        dinner=True,
        show_nutrition=True,
        tags=["vegan", "vegetarian"],
        combo_items=[
            dict(name="Red lentils, dry", quantity="1 cup", calories=680, fat=2, protein=48, carbs=120, fiber=21, sugar=4),
            dict(name="Coconut milk", quantity="1 cup", calories=445, fat=48, protein=5, carbs=6, fiber=2, sugar=3),
            dict(name="Onion, diced", quantity="1", calories=44, fat=0, protein=1, carbs=10, fiber=2, sugar=5),
            dict(name="Garlic", quantity="3 cloves", calories=13, fat=0, protein=1, carbs=3, fiber=0, sugar=0),
            dict(name="Curry powder", quantity="2 tbsp", calories=40, fat=2, protein=2, carbs=6, fiber=4, sugar=0),
            dict(name="Diced tomatoes", quantity="1 can", calories=90, fat=0, protein=4, carbs=20, fiber=5, sugar=12),
            dict(name="Spinach", quantity="2 cups", calories=14, fat=0, protein=2, carbs=2, fiber=1, sugar=0),
        ],
        instructions=[
            "Sauté onion and garlic until soft, then stir in curry powder.",
            "Add lentils, diced tomatoes, and coconut milk; simmer 20-25 minutes until lentils are tender.",
            "Stir in spinach until wilted and season to taste.",
        ],
    ),
    dict(
        title="Grilled Salmon with Asparagus",
        category="Combo",
        dinner=True,
        show_nutrition=True,
        tags=["mediterranean", "high-protein", "low-carb"],
        combo_items=[
            dict(name="Salmon fillet", quantity="6 oz", calories=350, fat=21, protein=39, carbs=0, fiber=0, sugar=0),
            dict(name="Asparagus", quantity="1 bunch", calories=27, fat=0, protein=3, carbs=5, fiber=3, sugar=2),
            dict(name="Olive oil", quantity="1 tbsp", calories=120, fat=14, protein=0, carbs=0, fiber=0, sugar=0),
            dict(name="Lemon", quantity="1/2", calories=8, fat=0, protein=0, carbs=3, fiber=1, sugar=1),
            dict(name="Garlic", quantity="2 cloves", calories=9, fat=0, protein=0, carbs=2, fiber=0, sugar=0),
        ],
        instructions=[
            "Toss asparagus with olive oil, minced garlic, salt, and pepper.",
            "Grill salmon skin-side down and asparagus alongside until salmon flakes easily, about 8-10 minutes.",
            "Finish with a squeeze of lemon before serving.",
        ],
    ),
    dict(
        title="Turkey Lettuce Wraps",
        category="Combo",
        lunch=True,
        snack=True,
        show_nutrition=True,
        tags=["keto", "low-carb", "quick", "high-protein"],
        combo_items=[
            dict(name="Ground turkey, cooked", quantity="1 lb", calories=640, fat=32, protein=88, carbs=0, fiber=0, sugar=0),
            dict(name="Butter lettuce leaves", quantity="8", calories=8, fat=0, protein=1, carbs=2, fiber=1, sugar=1),
            dict(name="Carrots, shredded", quantity="1/2 cup", calories=25, fat=0, protein=1, carbs=6, fiber=2, sugar=3),
            dict(name="Coconut aminos", quantity="2 tbsp", calories=20, fat=0, protein=1, carbs=3, fiber=0, sugar=2),
            dict(name="Green onion", quantity="2 stalks", calories=10, fat=0, protein=0, carbs=2, fiber=1, sugar=1),
        ],
        instructions=[
            "Brown the ground turkey in a skillet, breaking it up as it cooks.",
            "Stir in coconut aminos, shredded carrots, and green onion; cook 2-3 minutes more.",
            "Spoon into lettuce leaves and serve.",
        ],
    ),
    dict(
        title="Roasted Veggie Quinoa Bowl",
        category="Combo",
        lunch=True,
        dinner=True,
        show_nutrition=True,
        tags=["mediterranean", "vegetarian", "vegan"],
        combo_items=[
            dict(name="Quinoa, cooked", quantity="1 cup", calories=222, fat=4, protein=8, carbs=39, fiber=5, sugar=2),
            dict(name="Roasted zucchini", quantity="1 cup", calories=33, fat=1, protein=3, carbs=6, fiber=2, sugar=4),
            dict(name="Roasted bell peppers", quantity="1 cup", calories=46, fat=0, protein=1, carbs=11, fiber=3, sugar=7),
            dict(name="Chickpeas", quantity="1/2 cup", calories=105, fat=2, protein=5, carbs=18, fiber=5, sugar=3),
            dict(name="Tahini dressing", quantity="2 tbsp", calories=178, fat=16, protein=5, carbs=6, fiber=2, sugar=0),
        ],
        instructions=[
            "Toss zucchini, bell peppers, and chickpeas with olive oil and roast at 425°F for 20 minutes.",
            "Spoon quinoa into a bowl and top with the roasted vegetables and chickpeas.",
            "Drizzle with tahini dressing before serving.",
        ],
    ),
]


def seed() -> None:
    init_db()
    with Session(engine) as session:
        existing = {
            row.title: row
            for row in session.exec(select(Health).where(Health.source == "library")).all()
        }
        added = 0
        refreshed = 0
        for recipe in LIBRARY_RECIPES:
            if row := existing.get(recipe["title"]):
                if row.combo_items != recipe["combo_items"]:
                    row.combo_items = recipe["combo_items"]
                    session.add(row)
                    refreshed += 1
                continue
            session.add(Health(**recipe, source="library"))
            added += 1
        session.commit()
    print(f"Seeded {added} new library recipe(s); refreshed combo_items on {refreshed} existing.")


if __name__ == "__main__":
    seed()
