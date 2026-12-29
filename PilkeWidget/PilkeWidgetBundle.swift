import WidgetKit
import SwiftUI

@main
struct PilkeWidgetBundle: WidgetBundle {
    var body: some Widget {
        PilkeWidget()          // Home Screen small
        PilkeAccessoryWidget() // Lock Screen circular / rectangular / inline
    }
}
