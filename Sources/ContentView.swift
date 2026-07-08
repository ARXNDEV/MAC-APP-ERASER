import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: ZapModel

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                dropZone
            case .scanning:
                statusView(model.scanStatus.isEmpty ? "Scanning…" : model.scanStatus)
            case .results:
                resultsView
            case .deleting:
                statusView("Removing files…")
            case .done:
                doneView
            case .blocked:
                blockedView
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .alert("Delete permanently?", isPresented: $model.showPermanentDeleteConfirm) {
            Button("Delete Forever", role: .destructive) { model.performDeletion() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(model.selectedCount) items (\(LeftoverScanner.formatSize(model.selectedSize))) "
                + "will be deleted immediately, bypassing the Trash. This cannot be undone.")
        }
    }

    // MARK: - Idle / drop zone

    private var dropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(model.isDropTargeted ? Color.accentColor : Color.secondary)
            Text("Drop an app here")
                .font(.title2.weight(.semibold))
            Text("AppEraser finds every file the app left behind —\ncaches, preferences, support files — and removes them all.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Choose App…") { model.chooseApp() }
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    model.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: 2, dash: [8])
                )
                .padding(16)
        )
        .animation(.easeInOut(duration: 0.15), value: model.isDropTargeted)
    }

    private func statusView(_ text: String) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Results

    private var resultsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let icon = model.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 48, height: 48)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.appName).font(.title3.weight(.semibold))
                    if let bid = model.bundleID {
                        Text(bid).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(model.items.count) items found")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Select All") { model.setAllSelected(true) }
                            .controlSize(.small)
                        Button("Deselect All") { model.setAllSelected(false) }
                            .controlSize(.small)
                    }
                }
            }
            .padding()

            Divider()

            List($model.items) { $item in
                HStack {
                    Toggle("", isOn: $item.isSelected).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.url.lastPathComponent)
                            .lineLimit(1)
                        Text(item.url.deletingLastPathComponent().path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Text(item.category)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                    Text(LeftoverScanner.formatSize(item.size))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 80, alignment: .trailing)
                }
                .padding(.vertical, 2)
                .contextMenu {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                }
            }

            Divider()

            HStack {
                Toggle("Delete permanently (bypass Trash)", isOn: $model.deletePermanently)
                    .toggleStyle(.checkbox)
                Spacer()
                Text("\(model.selectedCount) selected · \(LeftoverScanner.formatSize(model.selectedSize))")
                    .foregroundStyle(.secondary)
                Button("Cancel") { model.reset() }
                Button(model.deletePermanently ? "Delete Forever" : "Move to Trash") {
                    model.requestDeletion()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedCount == 0)
                .tint(.red)
            }
            .padding()
        }
    }

    // MARK: - Done

    private var doneView: some View {
        VStack(spacing: 14) {
            Image(systemName: model.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(model.failures.isEmpty ? Color.green : Color.orange)
            Text(model.summary)
                .font(.title3)
                .multilineTextAlignment(.center)

            if !model.failures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Could not remove:")
                        .font(.callout.weight(.semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.failures) { failure in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(failure.url.path)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(failure.reason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 120)
                }
                .padding(12)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 480)

                Button("Remove with Admin Rights…") { model.retryFailedWithAdmin() }
            }

            Text("A record was saved to \(ZapModel.logFileURL.path)")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Button("Done") { model.reset() }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Blocked

    private var blockedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.orange)
            if let icon = model.appIcon {
                Image(nsImage: icon).resizable().frame(width: 48, height: 48)
            }
            Text(model.blockedReason)
                .font(.title3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("OK") { model.reset() }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Drop handling

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.pathExtension.lowercased() == "app" else { return }
            Task { @MainActor in
                ZapModel.shared.load(appURL: url)
            }
        }
        return true
    }
}
