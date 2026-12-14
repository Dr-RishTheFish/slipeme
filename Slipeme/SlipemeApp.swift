import SwiftUI

@main
struct SlipemeApp: App {
    @State private var viewModel = DeckViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 880, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") {
                    Task {
                        if let url = await FolderPicker.chooseFolder(startingAt: viewModel.selectedFolderURL) {
                            viewModel.loadFolder(url)
                        }
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        viewModel.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!viewModel.canUndo)
            }
        }
    }
}
