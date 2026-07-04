import SwiftUI
import VisionKit

struct BarcodeScanView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var manualCode = ""
    @State private var isLooking = false
    @State private var errorMessage: String?
    @State private var useManualEntry = false

    let onFound: (BarcodeLookupResult) -> Void

    private var scannerAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Group {
                if scannerAvailable && !useManualEntry {
                    ZStack(alignment: .bottom) {
                        BarcodeScannerRepresentable(
                            onScan: { code in Task { await lookup(code) } },
                            onError: { message in
                                errorMessage = message
                                useManualEntry = true
                            }
                        )
                        .ignoresSafeArea(edges: .bottom)

                        VStack(spacing: 8) {
                            if isLooking {
                                ProgressView().tint(.white)
                            }
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.white)
                                    .padding(8)
                                    .background(.black.opacity(0.6))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Text("Point your camera at a barcode")
                                .font(.footnote)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.6))
                                .clipShape(Capsule())
                        }
                        .padding(.bottom, 24)
                    }
                } else {
                    Form {
                        Section {
                            TextField("Barcode number", text: $manualCode)
                                .keyboardType(.numberPad)
                        } header: {
                            Text("Enter Barcode")
                        } footer: {
                            if !scannerAvailable {
                                Text("Live scanning isn't available on this device.")
                            }
                        }
                        if let errorMessage {
                            Section {
                                Text(errorMessage)
                                    .foregroundStyle(.red)
                                    .font(.footnote)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isLooking)
                }
                if scannerAvailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(useManualEntry ? "Use Camera" : "Enter Manually") {
                            useManualEntry.toggle()
                            errorMessage = nil
                        }
                        .disabled(isLooking)
                    }
                }
                if !scannerAvailable || useManualEntry {
                    ToolbarItem(placement: .confirmationAction) {
                        if isLooking {
                            ProgressView()
                        } else {
                            Button("Look Up") {
                                Task { await lookup(manualCode.trimmingCharacters(in: .whitespaces)) }
                            }
                            .disabled(manualCode.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isLooking)
    }

    private func lookup(_ code: String) async {
        guard !code.isEmpty, !isLooking else { return }
        isLooking = true
        errorMessage = nil
        defer { isLooking = false }
        do {
            let result = try await APIService.lookupBarcode(code)
            onFound(result)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct BarcodeScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        guard !controller.isScanning else { return }
        do {
            try controller.startScanning()
        } catch {
            onError(error.localizedDescription)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                    onScan(payload)
                    return
                }
            }
        }
    }
}

#Preview {
    BarcodeScanView { _ in }
}
