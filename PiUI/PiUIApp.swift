import SwiftUI
import SwiftData

@main
struct PiUIApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .modelContainer(for: [ExpenseCategoryModel.self, ExpenseEntryModel.self, IncomeItemModel.self])
        }
    }
}
