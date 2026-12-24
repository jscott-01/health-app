import PhotosUI
import SwiftUI
import UIKit

struct ComboGenerateView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var description = ""
    @State private var yieldAmount = ""
    @State private var recipeURL = ""
    @State private var selectedItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var showingCamera = false

    let onGenerate: (ComboGenerateResponse) -> Void

    var body: some View {
        NavigationStack {
            Form {
                // First, not last: at the bottom of the form the message
                // sat behind the keyboard, so a failed generate looked
                // like nothing had happened.
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    TextField("e.g. chicken stir fry with vegetables", text: $description, axis: .vertical)
                        .lineLimit(3...6)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text("Description")
                } footer: {
                    Text("Describe the dish, or paste recipe text directly. At least one of description, URL, or photo is required.")
                }

                Section("Yield") {
                    TextField("e.g. 4 servings, 6 cups", text: $yieldAmount)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Section {
                    TextField("https://", text: $recipeURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Recipe URL (optional)")
                } footer: {
                    Text("A recipe site, or a video link (YouTube, TikTok, Instagram) — the recipe is read from the captions and description.")
                }

                Section {
                    HStack {
                        PhotosPicker(selection: $selectedItem, matching: .images) {
                            HStack(spacing: 4) {
                                Image(systemName: "photo")
                                Text("Choose Photo")
                            }
                        }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Spacer()
                            Button {
                                showingCamera = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "camera")
                                    Text("Take Photo")
                                }
                            }
                        }
                    }
                    // Borderless keeps each button its own tap target. With
                    // the default style a form row fires every button in it
                    // at once, and the picker and the camera cancelled each
                    // other out, so neither opened.
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8)
                    if imageData != nil {
                        HStack {
                            Label("Photo Selected", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.blue)
                            Spacer()
                            Button("Remove") {
                                imageData = nil
                                selectedItem = nil
                            }
                            .foregroundStyle(.red)
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("Photo (optional)")
                } footer: {
                    Text("A photo of the dish or a picture of the recipe card.")
                }
            }
            .navigationTitle("Generate with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isGenerating)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isGenerating {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Button("Generate") {
                            Task { await runGenerate() }
                        }
                        .disabled(!hasInput)
                    }
                }
            }
        }
        .onChange(of: selectedItem) { _, item in
            Task {
                guard let item else { return }
                if let data = try? await item.loadTransferable(type: Data.self) {
                    imageData = compressedJPEG(from: data)
                }
            }
        }
        .interactiveDismissDisabled(isGenerating)
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCaptureView { data in
                imageData = compressedJPEG(from: data)
            }
        }
    }

    private var hasInput: Bool {
        !description.trimmingCharacters(in: .whitespaces).isEmpty ||
        !recipeURL.trimmingCharacters(in: .whitespaces).isEmpty ||
        imageData != nil
    }

    private func runGenerate() async {
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }

        var imageBase64: String?
        var imageMediaType: String?
        if let data = imageData {
            imageBase64 = data.base64EncodedString()
            imageMediaType = "image/jpeg"
        }

        let request = ComboGenerateRequest(
            description: description.trimmingCharacters(in: .whitespaces),
            yieldAmount: yieldAmount.trimmingCharacters(in: .whitespaces),
            imageBase64: imageBase64,
            imageMediaType: imageMediaType,
            url: recipeURL.trimmingCharacters(in: .whitespaces).isEmpty
                ? nil
                : recipeURL.trimmingCharacters(in: .whitespaces)
        )

        do {
            let result = try await APIService.generateCombo(request)
            onGenerate(result)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
