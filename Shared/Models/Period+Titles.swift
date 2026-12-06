import Foundation

extension Period {
    var shortTitle: String {
        switch self {
        case .today: "Today"
        case .sevenDays: "7D"
        case .thirtyDays: "30D"
        }
    }

    var title: String {
        switch self {
        case .today: "Today"
        case .sevenDays: "7 days"
        case .thirtyDays: "30 days"
        }
    }

    /// What the change is measured against.
    var comparison: String {
        switch self {
        case .today: "vs. this time yesterday"
        case .sevenDays: "vs. the 7 days before"
        case .thirtyDays: "vs. the 30 days before"
        }
    }
}
