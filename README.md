# HealthApp

[![Tests](https://github.com/jscott-01/health-app/actions/workflows/tests.yml/badge.svg)](https://github.com/jscott-01/health-app/actions/workflows/tests.yml)

A personal food and meal-planning tracker for iPhone, built with SwiftUI and a
FastAPI server. It runs locally, with the app in the iOS simulator and the
server on the same Mac.

## Features

- **Food list:** single foods and recipes with nutrition, links, and tags,
  filterable by tag, meal, or favorite.
- **Weekly meal calendar:** assign foods to meal slots, then drag, copy,
  paste, undo, and redo.
- **One-off meals:** a name and nutrition estimate from a description or
  photo.
- **Recipe generation:** from a description, a recipe page, a video link, or
  a photo.
- **Nutrition estimates:** calories, fat, protein, carbs, fiber, and sugar
  for a list of ingredients.

## Stack

- **App:** SwiftUI, iOS 17+, no third-party dependencies.
- **Server:** FastAPI, SQLModel, and SQLite, with a pytest suite.
- **AI:** the Anthropic API, called from the server and rate-limited per
  client.

## Design decisions

- **Windowed calendar:** the app loads and saves only the weeks around the
  visible one, never the full history.
- **Unknown is not zero:** missing nutrition values are stored as null on
  both the server and the app.
- **Daily snapshots:** the server copies the database before running
  migrations.
- **Single-user and local by design:** the server runs on the owner's Mac, so
  there are no accounts, CORS is open, and schema changes are small
  hand-written migrations that run at startup instead of a migration
  framework.

## Running it

1. Start the server by following [backend/README.md](backend/README.md). The
   AI features need an `ANTHROPIC_API_KEY`.
2. Open `HealthApp.xcodeproj` in Xcode and run it on a simulator.

## Working on the code

[CLAUDE.md](CLAUDE.md) covers the project layout, the domain model, the
gotchas, and a checklist for adding a field.
