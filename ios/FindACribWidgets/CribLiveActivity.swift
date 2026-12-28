import ActivityKit
import SwiftUI
import WidgetKit

// The Lock Screen card and Dynamic Island for Find A Crib's Live Activities
// (Shared/CribLive.swift has the rule: only a saved lottery or home, or the
// person's own home). The card itself is Shared/CribLiveCards.swift.
struct CribLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CribActivityAttributes.self) { context in
            CribLiveCard(a: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.92))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            let a = context.attributes
            return DynamicIsland {
                // priority 1: the label gets the room it needs before the
                // trailing side does ("Closes toni…" on the first capture).
                DynamicIslandExpandedRegion(.leading, priority: 1) {
                    HStack(spacing: 5) {
                        CribIslandLeading(a: a)
                        Text(a.islandLabel).font(.system(size: 13, weight: .semibold)).foregroundStyle(CribLiveColor.tint(a))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.leading, 4)
                    .environment(\.locale, a.lang.map(Locale.init(identifier:)) ?? .current)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CribIslandTrailing(a: a, state: context.state).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    CribIslandExpanded(a: a, state: context.state).padding(.horizontal, 4).padding(.bottom, 4)
                }
            } compactLeading: {
                CribIslandLeading(a: a)
            } compactTrailing: {
                CribIslandTrailing(a: a, state: context.state)
            } minimal: {
                CribIslandLeading(a: a)
            }
            .widgetURL(a.url)
            .keylineTint(CribLiveColor.tint(a))
        }
    }
}
