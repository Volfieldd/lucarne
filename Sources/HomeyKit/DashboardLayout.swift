import Foundation

extension WidgetKind {
    /// Widgets qui tiennent en demi-largeur (deux par ligne).
    public var isCompact: Bool {
        switch self {
        case .thermostat, .energyUsage, .insightsChartLine, .weather, .lightDevice, .speakerSmall, .note: true
        default: false
        }
    }
}

/// Lignes du panneau : les petits widgets vont par deux, les autres prennent toute la largeur.
/// Les piles faibles ne sont pas une carte mais un badge de l'en-tête.
public enum WidgetRow: Identifiable, Sendable {
    case single(DashboardWidget)
    case pair(DashboardWidget, DashboardWidget)

    public var id: String {
        switch self {
        case .single(let widget): widget.id
        case .pair(let left, let right): left.id + "+" + right.id
        }
    }

    public static func rows(_ widgets: [DashboardWidget]) -> [WidgetRow] {
        var rows: [WidgetRow] = []
        var pending: DashboardWidget?
        for widget in widgets where widget.kind != .batteriesDeviceLow {
            if widget.kind.isCompact {
                if let left = pending {
                    rows.append(.pair(left, widget))
                    pending = nil
                } else {
                    pending = widget
                }
            } else {
                if let left = pending { rows.append(.single(left)); pending = nil }
                rows.append(.single(widget))
            }
        }
        if let left = pending { rows.append(.single(left)) }
        return rows
    }
}
