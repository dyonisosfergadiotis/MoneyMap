//
//  ContentView.swift
//  PiUI
//
//  Created by Dyonisos Fergadiotis on 08.01.26
//

import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif
import SwiftData
import Combine
import Charts

fileprivate func colorFromHex(_ hex: String) -> Color {
    let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
    // Accept RRGGBB or RRGGBBAA
    var int: UInt64 = 0
    let scanner = Scanner(string: hex)
    guard scanner.scanHexInt64(&int) else { return Color.clear }

    if hex.count == 6 {
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    } else if hex.count == 8 {
        // Interpret as RRGGBBAA
        let r = Double((int >> 24) & 0xFF) / 255.0
        let g = Double((int >> 16) & 0xFF) / 255.0
        let b = Double((int >> 8) & 0xFF) / 255.0
        let a = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b, opacity: a)
    }

    return Color.clear
}
fileprivate func normalizedHex(_ s: String) -> String {
    s.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
}

fileprivate func hexFromColor(_ color: Color) -> String {
    #if canImport(UIKit)
    let ui = UIColor(color)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
    return String(format: "#%02X%02X%02X", Int((r*255).rounded()), Int((g*255).rounded()), Int((b*255).rounded()))
    #elseif canImport(AppKit)
    let ns = NSColor(color)
    let rgb = ns.usingColorSpace(.deviceRGB) ?? ns
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
    return String(format: "#%02X%02X%02X", Int((r*255).rounded()), Int((g*255).rounded()), Int((b*255).rounded()))
    #else
    return "#FFFFFF"
    #endif
}

public func adjustColor(_ color: Color, lightenBy: CGFloat) -> Color {
    // lightenBy > 0 -> move towards white, < 0 -> move towards black
    #if canImport(UIKit)
    let ui = UIColor(color)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
    #elseif canImport(AppKit)
    let ns = NSColor(color)
    let rgb = ns.usingColorSpace(.deviceRGB) ?? ns
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
    #else
    var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
    #endif

    let t = abs(lightenBy)
    if lightenBy >= 0 {
        r = r + (1 - r) * t
        g = g + (1 - g) * t
        b = b + (1 - b) * t
    } else {
        r = r * (1 - t)
        g = g * (1 - t)
        b = b * (1 - t)
    }

    return Color(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
}

fileprivate func appBackgroundGradient(baseHex: String, direction: String) -> LinearGradient {
    let base = colorFromHex(baseHex)
    let light = adjustColor(base, lightenBy: 0.18)
    let dark = adjustColor(base, lightenBy: -0.18)

    let start: UnitPoint = (direction == "bottomToTop") ? .bottom : .top
    let end: UnitPoint = (direction == "bottomToTop") ? .top : .bottom

    return LinearGradient(colors: [light, dark], startPoint: start, endPoint: end)
}

// MARK: - Date/Locale Helpers (cached)
fileprivate let deLocale = Locale(identifier: "de_DE")
fileprivate let deMonthSymbols: [String] = {
    let df = DateFormatter()
    df.locale = deLocale
    return df.monthSymbols
}()
fileprivate let deShortMonthSymbols: [String] = {
    let df = DateFormatter()
    df.locale = deLocale
    return df.shortMonthSymbols
}()
fileprivate func monthName(index: Int) -> String { deMonthSymbols[index] }
fileprivate func shortMonthName(index: Int) -> String { deShortMonthSymbols[index] }

// MARK: - Exchange Rates
@MainActor
final class ExchangeRatesStore: ObservableObject {
    static let shared = ExchangeRatesStore()

    @AppStorage("ratesCacheJSON") private var ratesCacheJSON: String = ""
    @AppStorage("ratesCacheDate") private var ratesCacheDate: Double = 0

    @Published private(set) var rates: [String: Double] = [:] // to-currency rate for 1 EUR

    private let session = URLSession(configuration: .default)

    func rate(for currency: String) -> Double {
        if currency.uppercased() == "EUR" { return 1.0 }
        return rates[currency.uppercased()] ?? 1.0
    }

    func convertFromEUR(_ amount: Double, to currency: String) -> Double {
        amount * rate(for: currency)
    }

    func convertToEUR(_ amount: Double, from currency: String) -> Double {
        let r = rate(for: currency)
        return r == 0 ? amount : amount / r
    }

    func loadIfNeeded(targets: [String]) async {
        // refresh if older than 12 hours or empty
        let twelveHours: TimeInterval = 12 * 60 * 60
        let now = Date().timeIntervalSince1970
        if !rates.isEmpty, now - ratesCacheDate < twelveHours {
            return
        }
        if let cached = try? JSONSerialization.jsonObject(with: Data(ratesCacheJSON.utf8)) as? [String: Double], !cached.isEmpty, now - ratesCacheDate < twelveHours {
            self.rates = cached
            return
        }
        await fetchLatest(targets: targets)
    }

    func fetchLatest(targets: [String]) async {
        let codes = Array(Set(targets.map { $0.uppercased() }.filter { $0 != "EUR" }))
        guard !codes.isEmpty else { return }
        let toParam = codes.joined(separator: ",")
        guard let url = URL(string: "https://api.frankfurter.app/latest?from=EUR&to=\(toParam)") else { return }
        do {
            let (data, _) = try await session.data(from: url)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ratesDict = json["rates"] as? [String: Double] {
                await MainActor.run {
                    self.rates = ratesDict
                    if let cachedData = try? JSONSerialization.data(withJSONObject: ratesDict),
                       let cachedString = String(data: cachedData, encoding: .utf8) {
                        self.ratesCacheJSON = cachedString
                        self.ratesCacheDate = Date().timeIntervalSince1970
                    }
                }
            }
        } catch {
            // keep old rates on failure
        }
    }
}

// MARK: - SwiftData Models
@Model
final class ExpenseCategoryModel: Identifiable {
    @Attribute(.unique) var id: UUID
    var name: String
    // Store color as RGBA components for persistence
    var colorRed: Double
    var colorGreen: Double
    var colorBlue: Double
    var colorAlpha: Double
    var isPersistent: Bool
    var iconName: String?
    var createdAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \ExpenseEntryModel.category)
    var entries: [ExpenseEntryModel] = []

    init(id: UUID = UUID(), name: String, color: Color, isPersistent: Bool, createdAt: Date? = Date(), iconName: String? = "eurosign.circle") {
        self.id = id
        self.name = name
        #if canImport(UIKit)
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        #elseif canImport(AppKit)
        let ns = NSColor(color)
        let rgb = ns.usingColorSpace(.deviceRGB) ?? ns
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        #endif
        self.colorRed = Double(r)
        self.colorGreen = Double(g)
        self.colorBlue = Double(b)
        self.colorAlpha = Double(a)
        self.isPersistent = isPersistent
        self.iconName = iconName ?? "eurosign.circle"
        self.createdAt = createdAt
    }

    var color: Color { Color(red: colorRed, green: colorGreen, blue: colorBlue, opacity: colorAlpha) }
}

enum Recurrence: String, CaseIterable, Identifiable, Codable {
    case once = "Einmalig"
    case monthly = "Monatlich"
    case bimonthly = "Zweimonatlich"
    case quarterly = "Vierteljährlich"
    case semiannual = "Halbjährlich"
    case annual = "Jährlich"
    var id: String { rawValue }
}

// MARK: - Recurrence Helper
fileprivate func isEntryActiveInMonth(_ entry: ExpenseEntryModel, targetMonth: Int, targetYear: Int) -> Bool {
    let cal = Calendar.current
    let entryComponents = cal.dateComponents([.year, .month], from: entry.date)
    let m = targetMonth
    let y = targetYear
    switch entry.recurrence {
    case .once:
        return entryComponents.year == y && entryComponents.month == m
    case .monthly:
        if let ey = entryComponents.year, let em = entryComponents.month {
            return (ey < y) || (ey == y && em <= m)
        }
        return false
    case .bimonthly:
        if let ey = entryComponents.year, let em = entryComponents.month {
            let start = DateComponents(year: ey, month: em)
            let target = DateComponents(year: y, month: m)
            let monthsDiff = (target.year! - start.year!) * 12 + (target.month! - start.month!)
            return monthsDiff >= 0 && monthsDiff % 2 == 0
        }
        return false
    case .quarterly:
        if let ey = entryComponents.year, let em = entryComponents.month {
            let start = DateComponents(year: ey, month: em)
            let target = DateComponents(year: y, month: m)
            let monthsDiff = (target.year! - start.year!) * 12 + (target.month! - start.month!)
            return monthsDiff >= 0 && monthsDiff % 3 == 0
        }
        return false
    case .semiannual:
        if let ey = entryComponents.year, let em = entryComponents.month {
            let start = DateComponents(year: ey, month: em)
            let target = DateComponents(year: y, month: m)
            let monthsDiff = (target.year! - start.year!) * 12 + (target.month! - start.month!)
            return monthsDiff >= 0 && monthsDiff % 6 == 0
        }
        return false
    case .annual:
        if let ey = entryComponents.year, let em = entryComponents.month {
            return (y - ey) >= 0 && (em == m)
        }
        return false
    }
}

@Model
final class ExpenseEntryModel: Identifiable {
    @Attribute(.unique) var id: UUID
    var title: String
    var amount: Double
    var date: Date
    var recurrenceRaw: String

    @Relationship var category: ExpenseCategoryModel?

    init(id: UUID = UUID(), title: String, amount: Double, date: Date, recurrence: Recurrence, category: ExpenseCategoryModel?) {
        self.id = id
        self.title = title
        self.amount = amount
        self.date = date
        self.recurrenceRaw = recurrence.rawValue
        self.category = category
    }

    var recurrence: Recurrence {
        get { Recurrence(rawValue: recurrenceRaw) ?? .once }
        set { recurrenceRaw = newValue.rawValue }
    }
}

@Model
final class IncomeItemModel: Identifiable {
    @Attribute(.unique) var id: UUID
    var name: String
    var amount: Double
    var date: Date

    init(id: UUID = UUID(), name: String, amount: Double, date: Date) {
        self.id = id
        self.name = name
        self.amount = amount
        self.date = date
    }
}

struct RingSegment { let amount: Double; let color: Color }

// Updated CategorySort enum for ascending/descending sorting by name and amount
enum CategorySort: String, CaseIterable, Identifiable {
    case nameAsc
    case nameDesc
    case amountAsc
    case amountDesc
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nameAsc: return "Name (aufwärts)"
        case .nameDesc: return "Name (abwärts)"
        case .amountAsc: return "Betrag (aufwärts)"
        case .amountDesc: return "Betrag (abwärts)"
        }
    }
}

// MARK: - Preview Detection Helper
fileprivate var isPreview: Bool {
    ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
}

// MARK: - ContentView
struct ContentView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\ExpenseCategoryModel.name, order: .forward)]) private var categories: [ExpenseCategoryModel]
    @Query(sort: \IncomeItemModel.date) private var incomes: [IncomeItemModel]
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]

    @State private var selectedMonthIndex: Int = Calendar.current.component(.month, from: Date()) - 1
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var categorySort: CategorySort = .nameAsc
    @State private var showStatistics: Bool = false
    @State private var showAddCategory: Bool = false
    @State private var showAddExpense: Bool = false

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"
    @AppStorage("defaultCategoryIcon") private var defaultCategoryIcon: String = "eurosign.circle"
    @AppStorage("appGradientLight1Hex") private var appGradientLight1Hex: String = "#FFFFFF"
    @AppStorage("appGradientLight2Hex") private var appGradientLight2Hex: String = "#F2F2F2"
    @AppStorage("appGradientLight3Hex") private var appGradientLight3Hex: String = "#E6E6E6"
    @AppStorage("appGradientDark1Hex") private var appGradientDark1Hex: String = "#000000"
    @AppStorage("appGradientDark2Hex") private var appGradientDark2Hex: String = "#0A0A0A"
    @AppStorage("appGradientDark3Hex") private var appGradientDark3Hex: String = "#131313"
    @AppStorage("appGradientDirection") private var appGradientDirection: String = "topToBottom" // or bottomToTop
    @AppStorage("hasOnboarded") private var hasOnboarded: Bool = false
    @AppStorage("userDisplayName") private var userDisplayName: String = ""
    @AppStorage("appBasePresetHex") private var appBasePresetHex: String = "#000000"
    @AppStorage("appAccentHex") private var appAccentHex: String = "#000000"

    @State private var showSettings: Bool = false
    @State private var showOnboarding: Bool = false
    @State private var showProfile: Bool = false
    @State private var showInfo: Bool = false
    @StateObject private var ratesStore = ExchangeRatesStore.shared

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("userProfileIcon") private var userProfileIcon: String = "person.crop.circle"

    // New computed properties for background gradient colors, gradient, and effective tint
    private var backgroundGradientColors: [Color] {
        let isDark = colorScheme == .dark
        if isDark {
            return [
                colorFromHex(appGradientDark1Hex),
                colorFromHex(appGradientDark2Hex),
                colorFromHex(appGradientDark3Hex)
            ]
        } else {
            return [
                colorFromHex(appGradientLight1Hex),
                colorFromHex(appGradientLight2Hex),
                colorFromHex(appGradientLight3Hex)
            ]
        }
    }

    private var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: backgroundGradientColors,
            startPoint: appGradientDirection == "bottomToTop" ? .bottomLeading : .topLeading,
            endPoint: appGradientDirection == "bottomToTop" ? .topTrailing : .bottomTrailing
        )
    }

    private var effectiveTint: Color {
        // Compute once to help the compiler and avoid duplicate work
        let normalized = normalizedHex(appAccentHex)
        // Treat both 3- and 6-digit whites as white; compare against 6-digit only
        let isWhite6 = (normalized == "FFFFFF")
        let isWhite3 = (normalized == "FFF")
        if isWhite6 || isWhite3 {
            return .gray
        } else {
            let c = colorFromHex(appAccentHex)
            return c
        }
    }

    var body: some View {
        NavigationStack {
            OverviewView(
                selectedMonthIndex: $selectedMonthIndex,
                selectedYear: $selectedYear,
                sort: $categorySort
            )
            .toolbar {
                contentViewToolbar
            }
        }
        .tint(effectiveTint)
        .background(
            backgroundGradient
                .ignoresSafeArea()
        )
        .environmentObject(ratesStore)
        .onAppear {
            seedPreviewDataIfNeeded()
            if !hasOnboarded { showOnboarding = true }
            Task { await ratesStore.loadIfNeeded(targets: [currencyCode, "USD","GBP","CHF","JPY","SEK","NOK","DKK","PLN","CZK","TRY","ALL"]) }
        }
        .onChange(of: hasOnboarded) { _, newValue in
            if newValue { showOnboarding = false }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                currencyCode: $currencyCode,
                defaultCategoryIcon: $defaultCategoryIcon,
                appGradientLight1Hex: $appGradientLight1Hex,
                appGradientLight2Hex: $appGradientLight2Hex,
                appGradientLight3Hex: $appGradientLight3Hex,
                appGradientDark1Hex: $appGradientDark1Hex,
                appGradientDark2Hex: $appGradientDark2Hex,
                appGradientDark3Hex: $appGradientDark3Hex,
                appGradientDirection: $appGradientDirection,
                appBasePresetHex: $appBasePresetHex,
                appAccentHex: $appAccentHex
            )
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showProfile) {
            ProfileSheet()
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showInfo) {
            InfoSheet()
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showStatistics) {
            StatisticsView(selectedMonthIndex: $selectedMonthIndex, selectedYear: $selectedYear)
                .environmentObject(ratesStore)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showAddCategory) {
            AddCategorySheet { name, color, isPersistent, icon in
                let new = ExpenseCategoryModel(name: name, color: color, isPersistent: isPersistent, iconName: icon)
                modelContext.insert(new)
                do { try modelContext.save() } catch { print("Save error: \(error)") }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddExpense) {
            AddExpenseSheet(categories: categories) { title, amount, date, recurrence, category in
                let entry = ExpenseEntryModel(title: title, amount: amount, date: date, recurrence: recurrence, category: category)
                modelContext.insert(entry)
                do { try modelContext.save() } catch { print("Save error: \(error)") }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(userDisplayName: $userDisplayName, hasOnboarded: $hasOnboarded)
                .interactiveDismissDisabled(true)
                .presentationDetents([.large])
        }
    }
    
    @ToolbarContentBuilder
    private var contentViewToolbar : some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button {
                    showProfile = true
                } label: {
                    Label(userDisplayName.isEmpty ? "Profil" : userDisplayName, systemImage: userProfileIcon)
                }

                Button {
                    showSettings = true
                } label: {
                    Label("Einstellungen", systemImage: "gearshape")
                }

                Button {
                    showInfo = true
                } label: {
                    Label("Info", systemImage: "info.circle")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .tint(.accentColor)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showStatistics = true
            } label: {
                Image( systemName: "chart.bar.xaxis")
                    .tint(.accentColor)
            }
        }

        ToolbarItem(placement: .bottomBar) {
            Button { showAddCategory = true } label: {
                Image(systemName: "tray").tint(.accentColor)
            }
        }

        ToolbarSpacer(placement: .bottomBar)

        ToolbarItem(placement: .bottomBar) {
            Menu {
                let months = deMonthSymbols
                let range = yearRange()
                if range.count == 1, let year = range.first {
                    ForEach(0..<months.count, id: \.self) { idx in
                        let name = months[idx]
                        Button(name) {
                            selectedYear = year
                            selectedMonthIndex = idx
                        }
                    }
                } else {
                    ForEach(range, id: \.self) { year in
                        Menu(String(year)) {
                            ForEach(0..<months.count, id: \.self) { idx in
                                let name = months[idx]
                                Button(name) {
                                    selectedYear = year
                                    selectedMonthIndex = idx
                                }
                            }
                        }
                    }
                }
            } label: {
                Text(monthYearLabel())
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }

        ToolbarSpacer(placement: .bottomBar)

        ToolbarItem(placement: .bottomBar) {
            Button { showAddExpense = true } label: {
                Image(systemName: "plus").tint(.accentColor)
            }
        }
    }

    // Only called in preview via .onAppear
    private func seedPreviewDataIfNeeded() {
        guard isPreview else { return }

        // avoid reseeding on every preview refresh
        let hasSeeded = UserDefaults.standard.bool(forKey: "previewSeeded")
        if hasSeeded { return }

        // categories
        let food = ExpenseCategoryModel(name: "Essen", color: .orange, isPersistent: true, iconName: "fork.knife")
        let transport = ExpenseCategoryModel(name: "Transport", color: .blue, isPersistent: true, iconName: "car")

        modelContext.insert(food)
        modelContext.insert(transport)

        // expenses
        let cal = Calendar.current
        let today = Date()

        let e1 = ExpenseEntryModel(title: "Supermarkt", amount: 23.40, date: today, recurrence: .once, category: food)
        let e2 = ExpenseEntryModel(title: "Bäcker", amount: 4.80, date: cal.date(byAdding: .day, value: -2, to: today) ?? today, recurrence: .once, category: food)

        let e3 = ExpenseEntryModel(title: "Bus Ticket", amount: 9.00, date: today, recurrence: .once, category: transport)
        let e4 = ExpenseEntryModel(title: "Tanken", amount: 42.10, date: cal.date(byAdding: .day, value: -5, to: today) ?? today, recurrence: .once, category: transport)

        modelContext.insert(e1)
        modelContext.insert(e2)
        modelContext.insert(e3)
        modelContext.insert(e4)

        try? modelContext.save()
        UserDefaults.standard.set(true, forKey: "previewSeeded")
    }
    
    // MARK: - Onboarding
    struct OnboardingView: View {
        @Binding var userDisplayName: String
        @Binding var hasOnboarded: Bool
        
        @AppStorage("appGradientLight1Hex") private var appGradientLight1Hex: String = "#73C7AD"
        @AppStorage("appGradientLight2Hex") private var appGradientLight2Hex: String = "#9ED9BF"
        @AppStorage("appGradientLight3Hex") private var appGradientLight3Hex: String = "#61B89E"
        @AppStorage("appGradientDark1Hex") private var appGradientDark1Hex: String = "#1A3833"
        @AppStorage("appGradientDark2Hex") private var appGradientDark2Hex: String = "#244D42"
        @AppStorage("appGradientDark3Hex") private var appGradientDark3Hex: String = "#142E29"

        @State private var step: Int = 0
        @Environment(\.colorScheme) private var colorScheme
        @FocusState private var nameFocused: Bool

        private let features: [(icon: String, title: String, subtitle: String)] = [
            ("chart.pie", "Monats-Überblick", "Sieh sofort, wo dein Geld hingeht."),
            ("plus.circle", "Einträge schnell hinzufügen", "Ausgabe, Datum und Wiederholung in Sekunden."),
            ("tag", "Kategorien mit Icons", "Eigene Farben, Icons und persistent schaltbar."),
            ("chart.bar.xaxis", "Statistiken", "Trends und Top-Kategorien pro Monat.")
        ]

        var body: some View {
            ZStack {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [colorFromHex(appGradientDark1Hex), colorFromHex(appGradientDark2Hex), colorFromHex(appGradientDark3Hex)]
                        : [colorFromHex(appGradientLight1Hex), colorFromHex(appGradientLight2Hex), colorFromHex(appGradientLight3Hex)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        Spacer(minLength: 10)

                        VStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 34, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(Color.accentColor)

                            Text(step == 0 ? "Willkommen" : "Alles klar")
                                .font(.system(size: 28, weight: .bold, design: .rounded))

                            if step == 0 {
                                Text("Sag mir kurz deinen Namen, dann legen wir los.")
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)
                            } else {
                                Text(verbatim: "hi " + (userDisplayName.isEmpty ? "du" : userDisplayName))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)
                            }
                        }
                        .padding(.top, 6)

                        Group {
                            if step == 0 {
                                VStack(spacing: 12) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "person.crop.circle")
                                            .font(.title3)
                                            .foregroundStyle(.secondary)

                                        TextField("Dein Name", text: $userDisplayName)
                                            .textInputAutocapitalization(.words)
                                            .autocorrectionDisabled()
                                            .focused($nameFocused)
                                            .onAppear { nameFocused = true }
                                    }
                                    .padding(12)
                                    .background(.thinMaterial)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                                    Button {
                                        let trimmed = userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                                        userDisplayName = trimmed
                                        if !trimmed.isEmpty {
                                            withAnimation(.easeInOut) { step = 1 }
                                        }
                                    } label: {
                                            HStack(spacing: 8) {
                                            Text("weiter")
                                            Image(systemName: "arrow.right").foregroundStyle(Color.accentColor)
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 14) {
                                    Text("Das kannst du hier machen")
                                        .font(.headline)

                                    VStack(spacing: 10) {
                                        ForEach(0..<features.count, id: \.self) { i in
                                            let f = features[i]
                                            HStack(alignment: .top, spacing: 12) {
                                                ZStack {
                                                    Circle().fill(Color.accentColor.opacity(0.18))
                                                    Image(systemName: f.icon)
                                                        .font(.system(size: 16, weight: .semibold))
                                                        .foregroundStyle(Color.accentColor)
                                                }
                                                .frame(width: 34, height: 34)

                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(f.title)
                                                        .font(.system(size: 16, weight: .semibold))
                                                    Text(f.subtitle)
                                                        .font(.subheadline)
                                                        .foregroundStyle(.secondary)
                                                }

                                                Spacer(minLength: 0)
                                            }
                                            .padding(12)
                                            .background(.thinMaterial)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)

                        if step != 0 {
                            Spacer(minLength: 90)
                        } else {
                            Spacer(minLength: 24)
                        }
                    }
                    .padding(.vertical, 24)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if step != 0 {
                    VStack(spacing: 10) {
                        Button {
                            hasOnboarded = true
                        } label: {
                            Text("los gehts")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            withAnimation(.easeInOut) { step = 0 }
                        } label: {
                            Text("name ändern")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(.thinMaterial)
                }
            }
        }
    }
    
    private func earliestRelevantDate() -> Date {
        var dates: [Date] = []
        dates.append(contentsOf: categories.compactMap { $0.createdAt })
        dates.append(contentsOf: entries.map { $0.date })
        dates.append(contentsOf: incomes.map { $0.date })
        return dates.min() ?? Date()
    }

    private func yearRange() -> [Int] {
        let cal = Calendar.current
        let startYear = cal.component(.year, from: earliestRelevantDate())
        let currentYear = cal.component(.year, from: Date())
        if startYear <= currentYear {
            return Array(startYear...currentYear)
        } else {
            return [currentYear]
        }
    }

    private func monthYearLabel() -> String {
        return "\(monthName(index: selectedMonthIndex).capitalized) \(selectedYear)"
    }

    private func incrementMonth(_ delta: Int) {
        var month = selectedMonthIndex + delta
        var year = selectedYear
        if month < 0 { month = 11; year -= 1 }
        if month > 11 { month = 0; year += 1 }
        selectedMonthIndex = month
        selectedYear = year
    }
    // (seedIfNeeded removed)
}

// MARK: - Profile Sheet
struct ProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("userDisplayName") private var userDisplayName: String = ""
    @AppStorage("userProfileIcon") private var userProfileIcon: String = "person.crop.circle"
    @AppStorage("userProfileHasImage") private var userProfileHasImage: Bool = false

    // UserDefaults key for storing PNG image data
    private let userProfileImageKey = "userProfileImageData"

    @State private var profileImageData: Data? = nil

    private func loadSavedImageData() -> Data? {
        profileImageData ?? UserDefaults.standard.data(forKey: userProfileImageKey)
    }

    private func saveImageData(_ data: Data) {
        UserDefaults.standard.set(data, forKey: userProfileImageKey)
        userProfileHasImage = true
        profileImageData = data
    }

    // macOS-only image picker
    #if canImport(AppKit)
    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["png","jpg","jpeg","heic","tiff"]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { resp in
            if resp == .OK, let url = panel.url, let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                saveImageData(png)
            }
        }
    }
    #else
    private func pickImage() {
        // Not available on this platform
    }
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section("Profil") {
                    HStack(spacing: 12) {
                        #if canImport(AppKit)
                        if userProfileHasImage, let data = loadSavedImageData(), let preview = NSImage(data: data) {
                            Image(nsImage: preview)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 44, height: 44)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.primary.opacity(0.06)))
                        } else {
                            Image(systemName: userProfileIcon)
                                .font(.system(size: 28))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 44, height: 44)
                                .background(.thinMaterial)
                                .clipShape(Circle())
                        }
                        #else
                        Image(systemName: userProfileIcon)
                            .font(.system(size: 28))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 44, height: 44)
                            .background(.thinMaterial)
                            .clipShape(Circle())
                        #endif

                        TextField("Name", text: $userDisplayName)
                            .textInputAutocapitalization(.words)
                    }

                    Toggle("Eigenes Bild verwenden", isOn: $userProfileHasImage)

                    if userProfileHasImage {
                        HStack {
                            Button("Bild wählen") { pickImage() }
                            Spacer()
                            Button("Entfernen") {
                                UserDefaults.standard.removeObject(forKey: userProfileImageKey)
                                userProfileHasImage = false
                                profileImageData = nil
                            }
                        }
                    } else {
                        TextField("Icon (SF Symbol)", text: $userProfileIcon)
                        HStack {
                            Text("Vorschau").foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: userProfileIcon)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            .navigationTitle("Profil bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Color.accentColor) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
            }
        }
    }
}

// MARK: - Info Sheet
struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("App-Informationen").font(.title2).bold()
                    Group {
                        Text("Autor: Beispiel Autor")
                        Text("Version: \(appVersion)")
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Link("GitHub (dummy)", destination: URL(string: "https://example.com/github")!)
                        Link("LinkedIn (dummy)", destination: URL(string: "https://example.com/linkedin")!)
                        Link("Website (dummy)", destination: URL(string: "https://example.com")!)
                    }
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Color.accentColor) }
                }
            }
        }
    }


}
// MARK: - Overview View
struct OverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \IncomeItemModel.date) private var incomes: [IncomeItemModel]
    @Query(sort: [SortDescriptor(\ExpenseCategoryModel.name, order: .forward)]) private var categories: [ExpenseCategoryModel]
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]

    @Binding var selectedMonthIndex: Int
    @Binding var selectedYear: Int
    @Binding var sort: CategorySort

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"

    @EnvironmentObject private var ratesStore: ExchangeRatesStore

    @AppStorage("appBasePresetHex") private var appBasePresetHex: String = "#73C7AD"
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appAccentHex") private var appAccentHex: String = "#000000"

    @State private var showIncomeEditor: Bool = false
    @State private var incomeAmountString: String = ""
    @State private var selectedCategoryForDetail: ExpenseCategoryModel?
    @State private var editingCategory: ExpenseCategoryModel?
    @State private var deleteCategory: ExpenseCategoryModel?
    @State private var showDeleteConfirm = false

    @AppStorage("appGradientLight1Hex") private var appGradientLight1Hex: String = "#73C7AD"
    @AppStorage("appGradientLight2Hex") private var appGradientLight2Hex: String = "#9ED9BF"
    @AppStorage("appGradientLight3Hex") private var appGradientLight3Hex: String = "#61B89E"
    @AppStorage("appGradientDark1Hex") private var appGradientDark1Hex: String = "#1A3833"
    @AppStorage("appGradientDark2Hex") private var appGradientDark2Hex: String = "#244D42"
    @AppStorage("appGradientDark3Hex") private var appGradientDark3Hex: String = "#142E29"
    @AppStorage("appGradientDirection") private var appGradientDirection: String = "topToBottom"
    

    private var monthSymbols: [String] { deMonthSymbols }

    private func isSameMonthYear(_ date: Date) -> Bool {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: date)
        return comps.year == selectedYear && (comps.month ?? 0) == (selectedMonthIndex + 1)
    }

    private var monthlyIncome: Double {
        incomes.filter { isSameMonthYear($0.date) }.reduce(0) { $0 + $1.amount }
    }

    private var perCategoryTotals: [(category: ExpenseCategoryModel, total: Double)] {
        categories.map { cat in
            let total = entries.filter { $0.category?.id == cat.id && isEntryActiveInMonth($0, targetMonth: selectedMonthIndex + 1, targetYear: selectedYear) }.reduce(0) { $0 + $1.amount }
            return (cat, total)
        }
    }

    // Updated sortedTotals to handle all four sort modes
    private func sortedTotals() -> [(category: ExpenseCategoryModel, total: Double)] {
        switch sort {
        case .nameAsc:
            return perCategoryTotals.sorted { $0.category.name.localizedCaseInsensitiveCompare($1.category.name) == .orderedAscending }
        case .nameDesc:
            return perCategoryTotals.sorted { $0.category.name.localizedCaseInsensitiveCompare($1.category.name) == .orderedDescending }
        case .amountAsc:
            return perCategoryTotals.sorted { $0.total < $1.total }
        case .amountDesc:
            return perCategoryTotals.sorted { $0.total > $1.total }
        }
    }

    private var totalExpenses: Double { perCategoryTotals.reduce(0) { $0 + $1.total } }
    private var remaining: Double { monthlyIncome - totalExpenses }
    // Replaced segments property with transparent remaining segment if needed
    private var segments: [RingSegment] {
        var segs = perCategoryTotals.map { RingSegment(amount: $0.total, color: $0.category.color) }
        let rem = monthlyIncome - totalExpenses
        if rem > 0 {
            // Add a transparent segment for the remaining amount so the base stroke shows through as the empty part
            segs.append(RingSegment(amount: rem, color: .clear))
        }
        return segs
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                let displayIncome = ratesStore.convertFromEUR(monthlyIncome, to: currencyCode)
                let displayTotal = ratesStore.convertFromEUR(totalExpenses, to: currencyCode)
                let displayRemaining = displayIncome - displayTotal

                RingOverview(
                    segments: segments,
                    income: displayIncome,
                    totalExpenses: displayTotal,
                    remaining: displayRemaining,
                    currencyCode: currencyCode
                )
                .padding(.horizontal)
                .padding(.top, 24)
                .padding(.bottom, 12)
                .onTapGesture {
                    incomeAmountString = String(format: "%.2f", displayIncome)
                    showIncomeEditor = true
                }

                Spacer(minLength: 20)

                let accentColor = colorFromHex(appAccentHex)

                List {
                    ForEach(sortedTotals(), id: \.category.id) { item in
                        HStack {
                            HStack(spacing: 10) {
                                Image(systemName: item.category.iconName ?? "eurosign.circle")
                                    .foregroundStyle(item.category.color)
                                Text(item.category.name)
                                    
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                            }
                            
                            Spacer()
                            let display = ratesStore.convertFromEUR(item.total, to: currencyCode)
                            Text(display, format: .currency(code: currencyCode))
                                .font(.headline)
                        }
                        .listRowBackground(accentColor.opacity(0))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedCategoryForDetail = item.category
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                editingCategory = item.category
                            } label: {
                                Label("", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteCategory = item.category
                                showDeleteConfirm = true
                            } label: {
                                Label("", systemImage: "trash")
                            }.tint(.red)
                        }
                    }
                }
                .listStyle(.plain)
                .sheet(isPresented: $showIncomeEditor) {
                    NavigationStack {
                        Form {
                            Section("Einkommen für \(monthName(index: selectedMonthIndex)) \(selectedYear)") {
                                TextField("Einkommen", text: $incomeAmountString)
                                    .keyboardType(.numbersAndPunctuation)
                            }
                        }
                        .navigationTitle("Einkommen ändern")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button { showIncomeEditor = false } label: { Image(systemName: "xmark").tint(Color.accentColor) }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button {
                                    let rawAmount = Double(incomeAmountString.replacingOccurrences(of: ",", with: ".")) ?? Double(incomeAmountString) ?? 0
                                    let eurAmount = ExchangeRatesStore.shared.convertToEUR(rawAmount, from: currencyCode)
                                    let cal = Calendar.current
                                    // collect all incomes for selected month/year
                                    let monthIncomes = incomes.filter { let c = cal.dateComponents([.year, .month], from: $0.date); return c.year == selectedYear && c.month == (selectedMonthIndex + 1) }
                                    if let first = monthIncomes.first {
                                        // overwrite first
                                        first.amount = eurAmount
                                        // delete any additional incomes for that month to ensure only one exists
                                        if monthIncomes.count > 1 {
                                            for extra in monthIncomes.dropFirst() { modelContext.delete(extra) }
                                        }
                                    } else {
                                        var comps = DateComponents()
                                        comps.year = selectedYear
                                        comps.month = selectedMonthIndex + 1
                                        comps.day = 1
                                        let date = cal.date(from: comps) ?? Date()
                                        let item = IncomeItemModel(name: "Einkommen", amount: eurAmount, date: date)
                                        modelContext.insert(item)
                                    }
                                    try? modelContext.save()
                                    showIncomeEditor = false
                                } label: { Image(systemName: "checkmark").tint(Color.accentColor) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("MoneyVisualiser")
            .navigationBarTitleDisplayMode(.inline)
        }
        .background(
            LinearGradient(
                colors: colorScheme == .dark
                    ? [colorFromHex(appGradientDark1Hex), colorFromHex(appGradientDark2Hex), colorFromHex(appGradientDark3Hex)]
                    : [colorFromHex(appGradientLight1Hex), colorFromHex(appGradientLight2Hex), colorFromHex(appGradientLight3Hex)],
                startPoint: appGradientDirection == "bottomToTop" ? .bottomLeading : .topLeading,
                endPoint: appGradientDirection == "bottomToTop" ? .topTrailing : .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .confirmationDialog("Kategorie löschen?", isPresented: $showDeleteConfirm, presenting: deleteCategory) { cat in
            Button("Löschen", role: .destructive) {
                modelContext.delete(cat)
                try? modelContext.save()
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Diese Kategorie und alle Einträge werden gelöscht.")
        }
        .sheet(item: $editingCategory) { cat in
            EditCategorySheet(category: cat)
        }
        .sheet(item: $selectedCategoryForDetail) { cat in
            CategoryDetailView(
                category: cat,
                selectedMonthIndex: $selectedMonthIndex,
                selectedYear: $selectedYear
            )
        }
    }

    private func incrementMonth(_ delta: Int) {
        var month = selectedMonthIndex + delta
        var year = selectedYear
        if month < 0 { month = 11; year -= 1 }
        if month > 11 { month = 0; year += 1 }
        selectedMonthIndex = month
        selectedYear = year
    }
}

// MARK: - Entries View
struct EntriesView: View {
        @AppStorage("appAccentHex") private var appAccentHex: String = "#000000"
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\ExpenseCategoryModel.name, order: .forward)]) private var categories: [ExpenseCategoryModel]
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]

    @State private var selectedCategoryId: UUID?
    @State private var showAddCategory: Bool = false
    @State private var showAddEntry: Bool = false
    @State private var editingEntry: ExpenseEntryModel?
    @State private var editingCategory: ExpenseCategoryModel?
    @State private var scrollToCategoryId: UUID?

    
    @AppStorage("currencyCode") private var currencyCode: String = "EUR"
    @EnvironmentObject private var ratesStore: ExchangeRatesStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appBasePresetHex") private var appBasePresetHex: String = "#73C7AD"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories) { category in
                                Button(action: { selectedCategoryId = category.id }) {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(category.color)
                                            .frame(width: 10, height: 10)
                                        Text(category.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                    }
                                    .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule().fill((selectedCategoryId == category.id) ? category.color.opacity(0.2) : Color.secondary.opacity(0.15))
                                )
                                .id(category.id)
                                .buttonStyle(.plain)
                                .simultaneousGesture(LongPressGesture().onEnded { _ in editingCategory = category })
                            }

                            Button { showAddCategory = true } label: {
                                Label("Kategorie", systemImage: "plus")
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Capsule().strokeBorder(.secondary.opacity(0.4)))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: scrollToCategoryId) { _, newValue in
                        if let id = newValue {
                            withAnimation { proxy.scrollTo(id, anchor: .trailing) }
                        }
                    }
                }

               
                
                let filtered = entriesForSelected()
                let accentColor = colorFromHex(appAccentHex)
                List {
                    if filtered.isEmpty {
                        Text("Keine Einträge").foregroundStyle(.secondary)
                    } else {
                        ForEach(filtered) { entry in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.title).font(.body)
                                    Text(entry.date, style: .date).font(.caption)
                                }
                                Spacer()
                                let display = ratesStore.convertFromEUR(entry.amount, to: currencyCode)
                                let amt = Text(display, format: .currency(code: currencyCode))
                                amt
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { delete(entry) } label: { Label("", systemImage: "trash").tint(.red)
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button { editingEntry = entry } label: { Label("", systemImage: "pencil") }
                                    .tint(.blue)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .listRowBackground(accentColor.opacity(0.12))

                HStack {
                    Spacer()
                    Button { showAddEntry = true } label: {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.15))
                            Image(systemName: "plus").font(.title2.bold()).tint(Color.accentColor)
                        }
                        .frame(width: 56, height: 56)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.vertical, 16)
            }
            .navigationTitle("Eintragen")
        }
        .onAppear {
            if selectedCategoryId == nil { selectedCategoryId = categories.last?.id }
        }
        .sheet(isPresented: $showAddCategory) {
            AddCategorySheet { name, color, isPersistent, icon in
                let new = ExpenseCategoryModel(name: name, color: color, isPersistent: isPersistent, iconName: icon)
                modelContext.insert(new)
                do { try modelContext.save() } catch { print("Save error: \(error)") }
                selectedCategoryId = new.id
                scrollToCategoryId = new.id
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddEntry) {
            if let catId = selectedCategoryId, let cat = categories.first(where: { $0.id == catId }) {
                AddEntrySheet(categoryName: cat.name) { title, amount, date, recurrence in
                    let entry = ExpenseEntryModel(title: title, amount: amount, date: date, recurrence: recurrence, category: cat)
                    modelContext.insert(entry)
                    do { try modelContext.save() } catch { print("Save error: \(error)") }
                }
                .presentationDetents([.medium])
            } else {
                AddEntrySheet(categoryName: "Kategorie") { _, _, _, _ in }
                    .presentationDetents([.medium])
            }
        }
        .sheet(item: $editingEntry) { entry in
            EditEntrySheet(entry: entry)
                .presentationDetents([.medium])
        }
        .sheet(item: $editingCategory) { cat in
            EditCategorySheet(category: cat)
                .presentationDetents([.medium])
        }
    }

    private func entriesForSelected() -> [ExpenseEntryModel] {
        guard let id = selectedCategoryId else { return [] }
        return entries.filter { $0.category?.id == id }.sorted { $0.date > $1.date }
    }

    private func delete(_ entry: ExpenseEntryModel) {
        modelContext.delete(entry)
        do { try modelContext.save() } catch { print("Save error: \(error)") }
    }
}

// MARK: - Ring Overview (segments + center text)
struct RingOverview: View {
    var segments: [RingSegment]
    var income: Double
    var totalExpenses: Double
    var remaining: Double
    var currencyCode: String

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, max(geo.size.height, geo.size.width * 0.7))
            let lineWidth = max(18.0, size * 0.08)

            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: lineWidth)
                SegmentedRing(segments: segments, lineWidth: lineWidth)
                VStack(spacing: 6) {
                    Text(remaining, format: .currency(code: currencyCode))
                        .font(.system(size: size * 0.12, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .foregroundStyle(remaining < 0 ? Color.red : Color.primary)
                    Text(income, format: .currency(code: currencyCode))
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .shadow(color: Color.black.opacity(0.12), radius: 1, x: 0, y: 1)
                    Text(totalExpenses, format: .currency(code: currencyCode))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .shadow(color: Color.black.opacity(0.12), radius: 1, x: 0, y: 1)
                }
                .multilineTextAlignment(.center)
                .padding()
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 300)
    }
}

struct SegmentedRing: View {
    var segments: [RingSegment]
    var lineWidth: CGFloat

    private var total: Double {
        let sum = segments.reduce(0) { $0 + max(0, $1.amount) }
        return sum == 0 ? 1 : sum
    }

    var body: some View {
        let epsilon = 0.002
        let slices: [(start: Double, end: Double, color: Color)] = {
            var result: [(Double, Double, Color)] = []
            var currentStart: Double = 0
            for (index, seg) in segments.enumerated() {
                let fraction = max(0, seg.amount) / total
                let rawEnd = currentStart + fraction
                let start = max(0, currentStart - (index == 0 ? 0 : epsilon))
                let end = min(1, rawEnd + (index == segments.count - 1 ? 0 : epsilon))
                result.append((start, end, seg.color))
                currentStart = rawEnd
            }
            return result
        }()

        return ZStack {
            ForEach(Array(slices.enumerated()), id: \.offset) { item in
                let slice = item.element
                RingSlice(start: slice.start, end: slice.end, color: slice.color, lineWidth: lineWidth)
            }
        }
    }
}

struct RingSlice: View {
    var start: Double
    var end: Double
    var color: Color
    var lineWidth: CGFloat

    var body: some View {
        Circle()
            .trim(from: CGFloat(start), to: CGFloat(end))
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .miter))
            .rotationEffect(.degrees(-90))
            .animation(.easeInOut, value: end - start)
    }
}

// MARK: - Add/Edit Sheets
struct AddCategorySheet: View {
    var onSave: (String, Color, Bool, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var color: Color = .blue
    @State private var isPersistent: Bool = true
    @State private var iconName: String = "eurosign.circle"
    @State private var iconCategoryIndex: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("") {
                    TextField("Name", text: $name) 
                    Toggle("Persistent", isOn: $isPersistent)
                    // Farb-Presets in einer horizontalen Reihe
                    let categoryPresets: [String] = [
                        "#FF9AA2", "#FFB482", "#FFE29A", "#C9F7A6", "#73C7AD",
                        "#88E0D0", "#A8D1FF", "#D7B2FF", "#D8C2A6", "#FFFFFF"
                    ]
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(categoryPresets, id: \.self) { hex in
                                let c = colorFromHex(hex)
                                Button {
                                    color = c
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(c)
                                            .frame(width: 36, height: 36)
                                            .overlay(Circle().stroke(Color.primary.opacity(0.06)))
                                        if normalizedHex(hexFromColor(color)) == normalizedHex(hex) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    

                    // Icon-Kategorien und Auswahl
                    let iconCategories: [(title: String, icons: [String])] = [
                        ("Essen", ["fork.knife", "cart", "takeoutbag.and.cup.and.straw", "cup.and.saucer", "wineglass", "birthday.cake", "leaf", "carrot", "fish", "basket", "bag", "takeoutbag", "cup.and.saucer.fill", "fork.knife.circle", "takeoutbag.and.cup.and.straw.fill"]),
                        ("Transport", ["car", "car.fill", "tram", "bicycle", "bus", "ferry", "airplane", "fuelpump", "scooter", "sailboat", "parkingsign", "bolt.car", "steeringwheel", "car.2", "car.rear"]),
                        ("Shopping", ["bag", "bag.fill", "cart", "cart.fill", "creditcard", "banknote", "gift", "tag", "tag.fill", "shippingbox", "barcode", "scissors", "basket", "tshirt", "purchased.circle"]),
                        ("Wohnen", ["house", "house.fill", "lightbulb", "wrench.and.screwdriver", "bed.double", "sofa", "sink", "washer", "flame", "bolt", "water.waves", "paintbrush", "hammer", "lock", "leaf.arrow.triangle.circlepath"]),
                        ("Freizeit", ["gamecontroller", "film", "ticket", "music.note", "guitars", "books.vertical", "theatermasks", "soccerball", "tennis.racket", "camera", "photo", "headphones", "puzzlepiece", "dice", "balloon"]),
                        ("Gesundheit", ["cross.case", "stethoscope", "pills", "bandage", "heart", "heart.text.square", "figure.walk", "figure.run", "bolt.heart", "lungs", "bed.double.circle", "brain.head.profile", "medal", "drop", "eye"])
                    ]

                    Picker("Kategorie", selection: $iconCategoryIndex) {
                        ForEach(iconCategories.indices, id: \.self) { idx in
                            Text(iconCategories[idx].title).tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Iconauswahl (scrollbar wie Farben)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(iconCategories[iconCategoryIndex].icons, id: \.self) { sym in
                                Button { iconName = sym } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.secondary.opacity(0.12))
                                            .frame(width: 44, height: 44)
                                        Image(systemName: sym)
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(iconName == sym ? Color.accentColor : .primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Kategorie hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").tint(.accentColor)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onSave(trimmed, color, isPersistent, iconName.isEmpty ? "eurosign.circle" : iconName)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").tint(Color.accentColor)
                    }
                }
            }
        }
    }
}

struct EditCategorySheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State var category: ExpenseCategoryModel

    @State private var name: String = ""
    @State private var color: Color = .blue
    @State private var isPersistent: Bool = true

    @State private var iconName: String = "eurosign.circle"
    @State private var iconCategoryIndex: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Kategorie bearbeiten") {
                    TextField("Name", text: $name)
                    // Farb-Presets in einer horizontalen Reihe
                    let categoryPresets: [String] = [
                        "#FF9AA2", "#FFB482", "#FFE29A", "#C9F7A6", "#73C7AD",
                        "#88E0D0", "#A8D1FF", "#D7B2FF", "#D8C2A6", "#FFFFFF"
                    ]
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(categoryPresets, id: \.self) { hex in
                                let c = colorFromHex(hex)
                                Button {
                                    color = c
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(c)
                                            .frame(width: 36, height: 36)
                                            .overlay(Circle().stroke(Color.primary.opacity(0.06)))
                                        if normalizedHex(hexFromColor(color)) == normalizedHex(hex) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Toggle("Persistent", isOn: $isPersistent)

                    // Icon-Kategorien und Auswahl
                    let iconCategories: [(title: String, icons: [String])] = [
                        ("Essen", ["fork.knife", "cart", "takeoutbag.and.cup.and.straw", "cup.and.saucer", "wineglass", "birthday.cake", "leaf", "carrot", "fish", "basket", "bag", "takeoutbag", "cup.and.saucer.fill", "fork.knife.circle", "takeoutbag.and.cup.and.straw.fill"]),
                        ("Transport", ["car", "car.fill", "tram", "bicycle", "bus", "ferry", "airplane", "fuelpump", "scooter", "sailboat", "parkingsign", "bolt.car", "steeringwheel", "car.2", "car.rear"]),
                        ("Shopping", ["bag", "bag.fill", "cart", "cart.fill", "creditcard", "banknote", "gift", "tag", "tag.fill", "shippingbox", "barcode", "scissors", "basket", "tshirt", "purchased.circle"]),
                        ("Wohnen", ["house", "house.fill", "lightbulb", "wrench.and.screwdriver", "bed.double", "sofa", "sink", "washer", "flame", "bolt", "water.waves", "paintbrush", "hammer", "lock", "leaf.arrow.triangle.circlepath"]),
                        ("Freizeit", ["gamecontroller", "film", "ticket", "music.note", "guitars", "books.vertical", "theatermasks", "soccerball", "tennis.racket", "camera", "photo", "headphones", "puzzlepiece", "dice", "balloon"]),
                        ("Gesundheit", ["cross.case", "stethoscope", "pills", "bandage", "heart", "heart.text.square", "figure.walk", "figure.run", "bolt.heart", "lungs", "bed.double.circle", "brain.head.profile", "medal", "drop", "eye"])
                    ]

                    Picker("Kategorie", selection: $iconCategoryIndex) {
                        ForEach(iconCategories.indices, id: \.self) { idx in
                            Text(iconCategories[idx].title).tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Iconauswahl (scrollbar wie Farben)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(iconCategories[iconCategoryIndex].icons, id: \.self) { sym in
                                Button { iconName = sym } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.secondary.opacity(0.12))
                                            .frame(width: 44, height: 44)
                                        Image(systemName: sym)
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(iconName == sym ? Color.accentColor : .primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .onAppear {
                name = category.name
                color = category.color
                isPersistent = category.isPersistent
                iconName = category.iconName ?? "eurosign.circle"
            }
            .navigationTitle("Kategorie bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").tint(.accentColor)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        category.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        #if canImport(UIKit)
                        let ui = UIColor(color)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                        #elseif canImport(AppKit)
                        let ns = NSColor(color)
                        let rgb = ns.usingColorSpace(.deviceRGB) ?? ns
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
                        #else
                        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
                        #endif
                        category.colorRed = Double(r)
                        category.colorGreen = Double(g)
                        category.colorBlue = Double(b)
                        category.colorAlpha = Double(a)
                        category.isPersistent = isPersistent
                        category.iconName = iconName
                        do { try modelContext.save() } catch { print("Save error: \(error)") }
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").tint(.accentColor)
                    }
                }
            }
        }
    }
}

struct AddEntrySheet: View {
    var categoryName: String
    var onSave: (String, Double, Date, Recurrence) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("currencyCode") private var currencyCode: String = "EUR"

    @State private var title: String = ""
    @State private var amountString: String = ""
    @State private var date: Date = Date()
    @State private var recurrence: Recurrence = .once

    private func parseAmount(_ text: String) -> Double {
        let locale = Locale.availableIdentifiers
            .compactMap(Locale.init(identifier:))
            .first { $0.currency?.identifier == currencyCode } ?? Locale(identifier: "en_US")
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        if let number = formatter.number(from: text) {
            return number.doubleValue
        }
        let altText: String
        if locale.decimalSeparator == "," {
            altText = text.replacingOccurrences(of: ".", with: ",")
        } else {
            altText = text.replacingOccurrences(of: ",", with: ".")
        }
        if let number = formatter.number(from: altText) {
            return number.doubleValue
        }
        return Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(categoryName)) {
                    TextField("Titel", text: $title)
                    TextField("Betrag", text: $amountString).keyboardType(.numbersAndPunctuation)
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                    Picker("Wiederholung", selection: $recurrence) {
                        ForEach(Recurrence.allCases) { r in Text(r.rawValue).tag(r) }
                    }
                }
            }
            .navigationTitle("Eintrag hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").tint(.accentColor)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let parsed = parseAmount(amountString)
                        let eurAmount = ExchangeRatesStore.shared.convertToEUR(parsed, from: currencyCode)
                        onSave(trimmed, eurAmount, date, recurrence)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
    }
}

struct EditEntrySheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currencyCode") private var currencyCode: String = "EUR"

    @State var entry: ExpenseEntryModel

    @State private var title: String = ""
    @State private var amountString: String = ""
    @State private var date: Date = Date()
    @State private var recurrence: Recurrence = .once

    private func parseAmount(_ text: String) -> Double {
        let locale = Locale.availableIdentifiers
            .compactMap(Locale.init(identifier:))
            .first { $0.currency?.identifier == currencyCode } ?? Locale(identifier: "en_US")
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        if let number = formatter.number(from: text) {
            return number.doubleValue
        }
        let altText: String
        if locale.decimalSeparator == "," {
            altText = text.replacingOccurrences(of: ".", with: ",")
        } else {
            altText = text.replacingOccurrences(of: ",", with: ".")
        }
        if let number = formatter.number(from: altText) {
            return number.doubleValue
        }
        return Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Eintrag bearbeiten") {
                    TextField("Titel", text: $title)
                    TextField("Betrag", text: $amountString).keyboardType(.numbersAndPunctuation)
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                    Picker("Wiederholung", selection: $recurrence) {
                        ForEach(Recurrence.allCases) { r in Text(r.rawValue).tag(r) }
                    }
                }
            }
            .onAppear {
                title = entry.title
                amountString = String(entry.amount)
                date = entry.date
                recurrence = entry.recurrence
            }
            .navigationTitle("Eintrag bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").foregroundStyle(Color.accentColor)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let parsed = parseAmount(amountString)
                        let eurAmount = ExchangeRatesStore.shared.convertToEUR(parsed, from: currencyCode)
                        entry.title = trimmed
                        entry.amount = eurAmount
                        entry.date = date
                        entry.recurrence = recurrence
                        try? modelContext.save()
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
    }
}

// MARK: - BottomComposeView combining categories, entries and inline add entry plus single monthly income
struct BottomComposeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\ExpenseCategoryModel.name, order: .forward)]) private var categories: [ExpenseCategoryModel]
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]
    @Query(sort: \IncomeItemModel.date) private var incomes: [IncomeItemModel]

    @Binding var selectedMonthIndex: Int
    @Binding var selectedYear: Int
    @Binding var sort: CategorySort

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"
    @AppStorage("defaultCategoryIcon") private var defaultCategoryIcon: String = "eurosign.circle"

    @EnvironmentObject private var ratesStore: ExchangeRatesStore

    @AppStorage("appBasePresetHex") private var appBasePresetHex: String = "#73C7AD"
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedCategoryId: UUID?

    // New state properties
    @State private var showAddCategory: Bool = false
    @State private var showAddExpense: Bool = false
    @State private var selectedCategoryForDetail: ExpenseCategoryModel?
    @State private var editingCategory: ExpenseCategoryModel?
    @State private var deleteCategory: ExpenseCategoryModel?
    @State private var showDeleteConfirm: Bool = false

    private func isSameMonthYear(_ date: Date) -> Bool {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: date)
        return comps.year == selectedYear && (comps.month ?? 0) == (selectedMonthIndex + 1)
    }

    private func entriesInSelectedMonth(for category: ExpenseCategoryModel) -> [ExpenseEntryModel] {
        let targetMonth = selectedMonthIndex + 1
        let targetYear = selectedYear
        let categoryId = category.id

        let filtered: [ExpenseEntryModel] = entries.filter { entry in
            // Match category first
            guard let cid = entry.category?.id, cid == categoryId else { return false }
            // Then evaluate recurrence for the selected month/year
            return isEntryActiveInMonth(entry, targetMonth: targetMonth, targetYear: targetYear)
        }
        return filtered
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                if categories.isEmpty {
                    Text("Keine Daten").foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    ForEach(sortedCategories()) { category in
                        HStack {
                            HStack(spacing: 10) {
                                Image(systemName: category.iconName ?? defaultCategoryIcon)
                                    .foregroundStyle(category.color)
                                Text(category.name)
                                    .foregroundStyle(colorScheme == .dark ? adjustColor(colorFromHex(appBasePresetHex), lightenBy: 0.12) : adjustColor(colorFromHex(appBasePresetHex), lightenBy: -0.12))
                                    .font(.headline)
                            }
                            .foregroundStyle(.red)
                            Spacer()
                            let display = ratesStore.convertFromEUR(totalForCategory(category), to: currencyCode)
                            let amountText = Text(display, format: .currency(code: currencyCode)).font(.headline)
                            amountText
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selectedCategoryForDetail = category }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button { editingCategory = category } label: { Label("Bearbeiten", systemImage: "pencil") }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { deleteCategory = category; showDeleteConfirm = true } label: { Label("", systemImage: "trash") }
                                .tint(.red)
                        }
                    }
                }
            }
                .listStyle(.plain)
                .listRowBackground(colorScheme == .dark ? adjustColor(colorFromHex(appBasePresetHex), lightenBy: 0.12).opacity(0.12) : adjustColor(colorFromHex(appBasePresetHex), lightenBy: -0.12).opacity(0.12))
        }
        .toolbar {
            toolbarItems
        }
        .confirmationDialog("Kategorie löschen?", isPresented: $showDeleteConfirm, presenting: deleteCategory) { cat in
            Button("Löschen", role: .destructive) {
                if let cat = deleteCategory {
                    modelContext.delete(cat)
                    do { try modelContext.save() } catch { print("Save error: \(error)") }
                    deleteCategory = nil
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Diese Kategorie und ihre Einträge werden gelöscht.")
        }
        .sheet(isPresented: $showAddCategory) {
            AddCategorySheet { name, color, isPersistent, icon in
                let new = ExpenseCategoryModel(name: name, color: color, isPersistent: isPersistent, iconName: icon)
                modelContext.insert(new)
                do { try modelContext.save() } catch { print("Save error: \(error)") }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddExpense) {
            AddExpenseSheet(categories: categories) { title, amount, date, recurrence, category in
                let entry = ExpenseEntryModel(title: title, amount: amount, date: date, recurrence: recurrence, category: category)
                modelContext.insert(entry)
                do { try modelContext.save() } catch { print("Save error: \(error)") }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $editingCategory) { cat in
            EditCategorySheet(category: cat).presentationDetents([.medium])
        }
        .sheet(item: $selectedCategoryForDetail) { cat in
            CategoryDetailView(category: cat, selectedMonthIndex: $selectedMonthIndex, selectedYear: $selectedYear)
                .presentationDetents([.medium])
        }
    }

    private func totalForCategory(_ cat: ExpenseCategoryModel) -> Double {
        entriesInSelectedMonth(for: cat).reduce(0) { $0 + $1.amount }
    }

    // Updated sortedCategories to handle all four sort modes
    private func sortedCategories() -> [ExpenseCategoryModel] {
        switch sort {
        case .nameAsc:
            return categories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .nameDesc:
            return categories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case .amountAsc:
            return categories.sorted { totalForCategory($0) < totalForCategory($1) }
        case .amountDesc:
            return categories.sorted { totalForCategory($0) > totalForCategory($1) }
        }
    }

    private func earliestRelevantDate() -> Date {
        var dates: [Date] = []
        dates.append(contentsOf: categories.compactMap { $0.createdAt })
        dates.append(contentsOf: entries.map { $0.date })
        return dates.min() ?? Date()
    }

    private func yearRange() -> [Int] {
        let cal = Calendar.current
        let startYear = cal.component(.year, from: earliestRelevantDate())
        let currentYear = cal.component(.year, from: Date())
        return Array(startYear...currentYear)
    }
    
    private func incrementMonth(_ delta: Int) {
        var month = selectedMonthIndex + delta
        var year = selectedYear
        if month < 0 { month = 11; year -= 1 }
        if month > 11 { month = 0; year += 1 }
        selectedMonthIndex = month
        selectedYear = year
    }
    
    private func monthYearLabel() -> String {
        return "\(monthName(index: selectedMonthIndex).capitalized) \(selectedYear)"
    }
    
    @ToolbarContentBuilder
    private var toolbarItems : some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button { showAddCategory = true } label: { Label("Kategorie", systemImage: "tray") }
        }
        ToolbarSpacer(placement: .bottomBar)
        ToolbarItem(placement: .bottomBar){
            Menu {
                let months = deMonthSymbols
                let range = yearRange()
                if range.count == 1, let year = range.first {
                    ForEach(0..<months.count, id: \.self) { idx in
                        let name = months[idx]
                        Button(name) {
                            selectedYear = year
                            selectedMonthIndex = idx
                        }
                    }
                } else {
                    ForEach(range, id: \.self) { year in
                        Menu(String(year)) {
                            ForEach(0..<months.count, id: \.self) { idx in
                                let name = months[idx]
                                Button(name) {
                                    selectedYear = year
                                    selectedMonthIndex = idx
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack {
                    Spacer(minLength: 0)
                    Text(monthYearLabel())
                        .multilineTextAlignment(.center)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20, coordinateSpace: .local)
                        .onEnded { value in
                            let dx = value.translation.width
                            if dx < -30 {
                                incrementMonth(1)
                            } else if dx > 30 {
                                incrementMonth(-1)
                            }
                        }
                )
            }
        }
        ToolbarSpacer(placement: .bottomBar)
        ToolbarItem(placement: .bottomBar){
            Button { showAddExpense = true } label: { Image(systemName: "plus").foregroundStyle(Color.accentColor) }
        }
    }
}

// MARK: - Additional Views for BottomComposeView

struct CategoryDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]
    var category: ExpenseCategoryModel

    @Binding var selectedMonthIndex: Int
    @Binding var selectedYear: Int

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"
    @EnvironmentObject private var ratesStore: ExchangeRatesStore

    @State private var editingEntry: ExpenseEntryModel?
    @State private var deleteEntry: ExpenseEntryModel?
    @State private var showDeleteConfirm: Bool = false

    var body: some View {
        NavigationStack {
            List {
                let catEntries = entries.filter { $0.category?.id == category.id && isEntryActiveInMonth($0, targetMonth: selectedMonthIndex + 1, targetYear: selectedYear) }
                ForEach(catEntries) { entry in
                    HStack {
                        HStack(spacing: 10) {
                            Image(systemName: category.iconName ?? "eurosign.circle")
                                .foregroundStyle(category.color)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title)
                                HStack(spacing: 8) {
                                    Text(entry.recurrence.rawValue)
                                    Text(entry.date, style: .date)
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        let display = ratesStore.convertFromEUR(entry.amount, to: currencyCode)
                        Text(display, format: .currency(code: currencyCode))
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button { editingEntry = entry } label: { Label("Bearbeiten", systemImage: "pencil") }.tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { deleteEntry = entry; showDeleteConfirm = true } label: { Label("", systemImage: "trash") }
                            .tint(.red)
                    }
                }
            }
            .navigationTitle(category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Image(systemName: category.iconName ?? "eurosign.circle")
                        .foregroundStyle(category.color)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    let total = entries
                        .filter {
                            $0.category?.id == category.id &&
                            isEntryActiveInMonth(
                                $0,
                                targetMonth: selectedMonthIndex + 1,
                                targetYear: selectedYear
                            )
                        }
                        .reduce(0) { $0 + $1.amount }

                    let display = ratesStore.convertFromEUR(total, to: currencyCode)
                    Text(display, format: .currency(code: currencyCode))
                        .font(.headline)
                }
            }
            .confirmationDialog("Eintrag löschen?", isPresented: $showDeleteConfirm, presenting: deleteEntry) { item in
                Button("Löschen", role: .destructive) {
                    if let item = deleteEntry {
                        modelContext.delete(item)
                        try? modelContext.save()
                        deleteEntry = nil
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in Text("Dieser Eintrag wird gelöscht.") }
            .sheet(item: $editingEntry) { item in
                EditEntrySheet(entry: item).presentationDetents([.medium])
            }
        }
    }
}

struct AddExpenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    var categories: [ExpenseCategoryModel]
    var onSave: (String, Double, Date, Recurrence, ExpenseCategoryModel) -> Void

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"

    @State private var title: String = ""
    @State private var amountString: String = ""
    @State private var date: Date = Date()
    @State private var recurrence: Recurrence = .once
    @State private var selectedCategoryId: UUID?

    private func parseAmount(_ text: String) -> Double {
        let locale = Locale.availableIdentifiers
            .compactMap(Locale.init(identifier:))
            .first { $0.currency?.identifier == currencyCode } ?? Locale(identifier: "en_US")
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        if let number = formatter.number(from: text) {
            return number.doubleValue
        }
        let altText: String
        if locale.decimalSeparator == "," {
            altText = text.replacingOccurrences(of: ".", with: ",")
        } else {
            altText = text.replacingOccurrences(of: ",", with: ".")
        }
        if let number = formatter.number(from: altText) {
            return number.doubleValue
        }
        return Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("") {
                    TextField("Titel", text: $title)
                    TextField("Betrag", text: $amountString).keyboardType(.numbersAndPunctuation)
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                    Picker("Wiederholung", selection: $recurrence) {
                        ForEach(Recurrence.allCases) { r in Text(r.rawValue).tag(r) }
                    }
                }
                Section("Kategorie") {
                    Menu {
                        ForEach(categories) { cat in
                            Button(cat.name) { selectedCategoryId = cat.id }
                        }
                    } label: {
                        HStack {
                            Text("Kategorie")
                            Spacer()
                            Text(selectedCategoryName() ?? "Wählen")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Ausgabe hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let parsed = parseAmount(amountString)
                        let eurAmount = ExchangeRatesStore.shared.convertToEUR(parsed, from: currencyCode)
                        guard let id = selectedCategoryId, let cat = categories.first(where: { $0.id == id }) else { return }
                        onSave(trimmed, eurAmount, date, recurrence, cat)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
    }

    private func selectedCategoryName() -> String? {
        guard let id = selectedCategoryId, let cat = categories.first(where: { $0.id == id }) else { return nil }
        return cat.name
    }
}

struct SettingsView: View {
    @Binding var currencyCode: String
    @Binding var defaultCategoryIcon: String
    @Binding var appGradientLight1Hex: String
    @Binding var appGradientLight2Hex: String
    @Binding var appGradientLight3Hex: String
    @Binding var appGradientDark1Hex: String
    @Binding var appGradientDark2Hex: String
    @Binding var appGradientDark3Hex: String
    @Binding var appGradientDirection: String
    @Binding var appBasePresetHex: String
    @Binding var appAccentHex: String

    @Environment(\.dismiss) private var dismiss

    // include Turkish Lira
    private let currencies = ["EUR","USD","GBP","CHF","JPY","SEK","NOK","DKK","PLN","CZK","TRY","ALL"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Währung") {
                    Picker("Währung", selection: $currencyCode) {
                        ForEach(currencies, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                }

                Section("Hintergrund-Gradient") {
                    Text("Hintergrundfarbe auswählen").font(.headline)

                    // Preset base pastel rainbow (6), first is mint green (default)
                    let presets: [String] = ["#000000", "#73C7AD", "#7FB3FF", "#C6A5FF", "#FFB3D1", "#FFD2A6", "#FFF4A3"]

                    HStack(spacing: 12) {
                        ForEach(presets, id: \.self) { p in
                            let base = colorFromHex(p)
                            // stronger light/dark separations for clearer contrast
                            let light1 = hexFromColor(adjustColor(base, lightenBy: 0.30))
                            let light2 = hexFromColor(adjustColor(base, lightenBy: 0.12))
                            let light3 = hexFromColor(adjustColor(base, lightenBy: -0.03))
                            let dark1 = hexFromColor(adjustColor(base, lightenBy: -0.18))
                            let dark2 = hexFromColor(adjustColor(base, lightenBy: -0.36))
                            let dark3 = hexFromColor(adjustColor(base, lightenBy: -0.60))

                            Button {
                                // apply base preset and derive light/dark stops
                                if p == "#000000" {
                                    // special neutral black/white preset
                                    appGradientLight1Hex = "#FFFFFF"
                                    appGradientLight2Hex = "#F2F2F2"
                                    appGradientLight3Hex = "#E6E6E6"
                                    appGradientDark1Hex = "#000000"
                                    appGradientDark2Hex = "#0A0A0A"
                                    appGradientDark3Hex = "#131313"
                                    // neutral accent: use black by default
                                    appAccentHex = "#000000"
                                } else {
                                    appGradientLight1Hex = light1
                                    appGradientLight2Hex = light2
                                    appGradientLight3Hex = light3
                                    appGradientDark1Hex = dark1
                                    appGradientDark2Hex = dark2
                                    appGradientDark3Hex = dark3
                                    // derive and set accent from the same base for consistency
                                    let accentHex = hexFromColor(adjustColor(base, lightenBy: -0.18))
                                    appAccentHex = accentHex
                                }
                                // remember selected base preset and derived gradient stops
                                appBasePresetHex = p
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(colorFromHex(p))
                                        .frame(width: 34, height: 34)
                                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
                                    if normalizedHex(appBasePresetHex) == normalizedHex(p) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Color.accentColor) }
                }
            }
        }
    }
}

// MARK: - New Statistics View and related

enum StatsMode: String, CaseIterable, Identifiable {
    case months, categories
    var id: String { rawValue }
    var title: String { self == .months ? "Monate" : "Kategorien" }
}

struct StatisticsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\ExpenseCategoryModel.name, order: .forward)]) private var categories: [ExpenseCategoryModel]
    @Query(sort: \ExpenseEntryModel.date, order: .reverse) private var entries: [ExpenseEntryModel]

    @Binding var selectedMonthIndex: Int
    @Binding var selectedYear: Int

    @AppStorage("currencyCode") private var currencyCode: String = "EUR"
    @EnvironmentObject private var ratesStore: ExchangeRatesStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    MonthlyStackedBarsView(year: selectedYear, categories: categories, entries: entries)
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 16).fill(.thinMaterial))
                        .padding(.horizontal)

                    CategoriesDonutView(monthIndex: selectedMonthIndex, year: selectedYear, categories: categories, entries: entries)
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 16).fill(.thinMaterial))
                        .padding(.horizontal)

                    MonthlyCumulativeLineView(year: selectedYear, categories: categories, entries: entries)
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 16).fill(.thinMaterial))
                        .padding(.horizontal)

                    TopCategoriesBarView(monthIndex: selectedMonthIndex, year: selectedYear, categories: categories, entries: entries)
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 16).fill(.thinMaterial))
                        .padding(.horizontal)
                }
            }
            .navigationTitle("Statistiken")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct MonthlyStackedBarsView: View {
    var year: Int
    var categories: [ExpenseCategoryModel]
    var entries: [ExpenseEntryModel]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ausgaben pro Monat (\(year))")
            Chart {
                ForEach(0..<12, id: \.self) { month in
                    let totals = totalsForMonth(month: month+1, year: year)
                    ForEach(totals, id: \.category.id) { item in
                        BarMark(
                            x: .value("Monat", monthShortName(month)),
                            y: .value("Betrag", item.total)
                        )
                        .foregroundStyle(item.category.color)
                        .position(by: .value("Kategorie", item.category.name))
                    }
                }
            }
            .chartLegend(.hidden)
            .frame(height: 260)
        }
    }

    private func totalsForMonth(month: Int, year: Int) -> [(category: ExpenseCategoryModel, total: Double)] {
        categories.map { cat in
            let total = entries.filter { $0.category?.id == cat.id && isEntryActiveInMonth($0, targetMonth: month, targetYear: year) }.reduce(0) { $0 + $1.amount }
            return (cat, total)
        }.filter { $0.total > 0 }
    }

    private func monthShortName(_ month: Int) -> String {
        return deShortMonthSymbols[month].capitalized
    }
}

private struct CategoriesDonutView: View {
    var monthIndex: Int
    var year: Int
    var categories: [ExpenseCategoryModel]
    var entries: [ExpenseEntryModel]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let data = totalsForSelected()
            Text("Kategorien-Anteile für \(label())").bold()
            Chart(data, id: \.category.id) { item in
                SectorMark(
                    angle: .value("Anteil", item.total),
                    innerRadius: .ratio(0.55)
                )
                .foregroundStyle(item.category.color)
            }
            .chartLegend(position: .bottom, alignment: .center, spacing: 8)
            .frame(height: 260)
        }
    }

    private func totalsForSelected() -> [(category: ExpenseCategoryModel, total: Double)] {
        let month = monthIndex + 1
        return categories.map { cat in
            let total = entries.filter { $0.category?.id == cat.id && isEntryActiveInMonth($0, targetMonth: month, targetYear: year) }.reduce(0) { $0 + $1.amount }
            return (cat, total)
        }.filter { $0.total > 0 }
    }

    private func label() -> String {
        return "\(monthName(index: monthIndex).capitalized) \(year)"
    }
}

struct MonthlyCumulativeLineView: View {
    var year: Int
    var categories: [ExpenseCategoryModel]
    var entries: [ExpenseEntryModel]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kumulierte Ausgaben (\(year))")

            Chart {
                let monthlyTotals: [(month: Int, total: Double)] = (1...12).map { m in
                    let total = categories.reduce(0) { acc, cat in
                        acc + entries
                            .filter {
                                $0.category?.id == cat.id &&
                                isEntryActiveInMonth($0, targetMonth: m, targetYear: year)
                            }
                            .reduce(0) { $0 + $1.amount }
                    }
                    return (m, total)
                }

                let cumulative: [(month: Int, value: Double)] =
                    monthlyTotals.reduce(into: []) { acc, item in
                        let prev = acc.last?.value ?? 0
                        acc.append((item.month, prev + item.total))
                    }

                ForEach(cumulative, id: \.month) { item in
                    LineMark(
                        x: .value("Monat", monthShortName(item.month - 1)),
                        y: .value("Kumuliert", item.value)
                    )

                    AreaMark(
                        x: .value("Monat", monthShortName(item.month - 1)),
                        y: .value("Kumuliert", item.value)
                    )
                    .foregroundStyle(.blue.opacity(0.2))
                }
            }
            .chartYAxisLabel("EUR")
            .frame(height: 260)
        }
    }

    private func monthShortName(_ monthIndex: Int) -> String {
        return deShortMonthSymbols[monthIndex].capitalized
    }
}

private struct TopCategoriesBarView: View {
    var monthIndex: Int
    var year: Int
    var categories: [ExpenseCategoryModel]
    var entries: [ExpenseEntryModel]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Top Kategorien in \(label())").bold()
            let data = totalsForSelected().sorted { $0.total > $1.total }
            Chart(data.prefix(6), id: \.category.id) { item in
                BarMark(
                    x: .value("Betrag", item.total),
                    y: .value("Kategorie", item.category.name)
                )
                .foregroundStyle(item.category.color)
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 260)
        }
    }

    private func totalsForSelected() -> [(category: ExpenseCategoryModel, total: Double)] {
        let month = monthIndex + 1
        return categories.map { cat in
            let total = entries.filter { $0.category?.id == cat.id && isEntryActiveInMonth($0, targetMonth: month, targetYear: year) }.reduce(0) { $0 + $1.amount }
            return (cat, total)
        }.filter { $0.total > 0 }
    }

    private func label() -> String {
        return "\(monthName(index: monthIndex).capitalized) \(year)"
    }
}

#Preview("Onboarding") {
    struct OnboardingPreviewHost: View {
        @State var name = "dino"
        @State var onboarded = false

        var body: some View {
            ContentView.OnboardingView(userDisplayName: $name, hasOnboarded: $onboarded)
        }
    }

    return OnboardingPreviewHost()
}

#Preview {
    ContentView()
}

// Accent-aware styling for toolbar icons and improved text readability
private extension View {
    /// Styles SF Symbol-based toolbar icons to use the app's accent color
    /// and a hierarchical rendering that looks great in light/dark mode.
    func toolbarIconStyle() -> some View {
        self
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.tint)
    }
}

