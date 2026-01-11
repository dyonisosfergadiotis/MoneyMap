import SwiftUI
import SwiftData

@main
struct PiUIApp: App {
    var body: some Scene {
        WindowGroup {
            RootStyledView {
                ContentView()
                    .modelContainer(for: [ExpenseCategoryModel.self, ExpenseEntryModel.self, IncomeItemModel.self])
            }
        }
    }
}
private struct RootStyledView<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            Group {
                if colorScheme == .dark {
                    Color.softBackgroundDark
                } else {
                    Color.softBackgroundLight
                }
            }
            .ignoresSafeArea()

            content
        }
        .tint(.dynamicAccent)
    }
}

