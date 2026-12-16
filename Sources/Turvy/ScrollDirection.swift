enum ScrollDirection: String, CaseIterable, Identifiable {
    case natural, classic

    var id: Self { self }

    var title: String {
        switch self {
        case .natural: "Natural"
        case .classic: "Classic"
        }
    }

    var opposite: Self { self == .natural ? .classic : .natural }
}
