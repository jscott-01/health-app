# HealthApp

[![Backend tests](https://github.com/jscott-01/health-app/actions/workflows/tests.yml/badge.svg)](https://github.com/jscott-01/health-app/actions/workflows/tests.yml)
[![iOS tests](https://github.com/jscott-01/health-app/actions/workflows/ios-tests.yml/badge.svg)](https://github.com/jscott-01/health-app/actions/workflows/ios-tests.yml)

A personal food tracker and meal planner for iPhone, built with SwiftUI and a
FastAPI server. Everything runs locally on a Mac: the app in the iOS
simulator and the server alongside it.

## Screenshots

### Meal calendar

| Week view | Meal slot | Edit mode | Adding to calendar |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/calendar.png" width="180" alt="Weekly meal calendar with daily nutrition totals"> | <img src="docs/screenshots/meal-slot.png" width="180" alt="A meal slot showing its foods and nutrition"> | <img src="docs/screenshots/calendar-edit.png" width="180" alt="Calendar edit mode with three meal slots selected"> | <img src="docs/screenshots/food-picker.png" width="180" alt="Food list in selection mode with two foods picked for a meal slot"> |

### Foods

| Food list | Expanded view | Combo |
| :---: | :---: | :---: |
| <img src="docs/screenshots/food-list-condensed.png" width="240" alt="Condensed food list of items and combos"> | <img src="docs/screenshots/food-list.png" width="240" alt="Expanded food list with nutrition, meal badges, and favorites"> | <img src="docs/screenshots/combo.png" width="240" alt="Combo detail with nutrition, servings, and ingredients"> |

### Adding and editing foods

| New item | New combo | Generate with AI | Edit combo |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/new-item.png" width="180" alt="New item form with a title entered and the Estimate button showing"> | <img src="docs/screenshots/new-combo.png" width="180" alt="New combo form"> | <img src="docs/screenshots/generate.png" width="180" alt="Generate with AI form filled in with a recipe description"> | <img src="docs/screenshots/combo-edit.png" width="180" alt="Combo edit form with per-ingredient nutrition"> |

## Features

- **Food list:** items (single foods) and combos (recipes) with nutrition,
  links, and tags, filterable by tag, meal, or favorite
- **Weekly meal calendar:** assign foods to meal slots, then drag, copy,
  paste, undo, and redo
- **One-off meals:** a name and nutrition estimate from a description or
  photo
- **AI recipe generation and editing:** generate from a description, a recipe
  page, a video link, or a photo; edit with a typed instruction
- **Nutrition estimates:** calories, fat, protein, carbs, fiber, and sugar
  for an item or each ingredient of a combo, with an option to display net
  carbs

## Stack

- **App:** SwiftUI, iOS 17+, no third-party dependencies, with XCTest unit
  tests
- **Server:** FastAPI, SQLModel, and SQLite, with a pytest suite
- **AI:** the Anthropic API, called from the server and rate-limited per
  client

## Design decisions

- **Windowed calendar:** the app loads and saves only the weeks around the
  visible one, never the full history.
- **Unknown is not zero:** missing nutrition values are stored as null on
  both the server and the app.
- **Deleting keeps history:** a deleted food is archived, not removed, while
  meals still use it, so past meals keep their name and nutrition.
- **Daily snapshots:** the server copies the database before running
  migrations.
- **Single-user and local by design:** the server runs on the owner's Mac, so
  there are no accounts, and schema changes are small hand-written migrations
  that run at startup instead of a migration framework.

## Running it

1. Start the server by following [backend/README.md](backend/README.md). The
   AI features need an `ANTHROPIC_API_KEY`, set in `backend/.env` as
   `ANTHROPIC_API_KEY=your-key`; their usage is billed to your Anthropic
   account. Everything else works without a key.
2. Open `HealthApp.xcodeproj` in Xcode and run it on a simulator.

## Working on the code

Run the app's tests with Cmd-U in Xcode, and the server's with pytest (see
[backend/README.md](backend/README.md#test)). Neither needs an API key.

[CLAUDE.md](CLAUDE.md) covers the project layout, the domain model, the
gotchas, and a checklist for adding a field.
