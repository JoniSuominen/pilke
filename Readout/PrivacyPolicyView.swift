import SwiftUI

struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Data you choose to connect") {
                    Text("The app reads the Apple Health categories, Oura account metrics, and calendars you authorize. Health, calendar, and reminder connections read records on this device. Oura account access retrieves data from Oura over the network.")
                    Text("Weather and air quality are fetched from Open-Meteo using a coordinate rounded to about 1 km, either your approximate location or a city you choose. City search sends the text you type to Open-Meteo.")
                }
                Section("Storage and sharing") {
                    Text("A local cache stores the values needed by the app and widgets in their shared app container. A photo you choose as a widget background is copied there and never uploaded. Widgets may refresh weather, Apple Health, Calendar, and Oura values themselves. Oura credentials are protected in the iOS Keychain and shared only between the app and its widget. The widget reads Oura with them; only the app signs in, renews, or removes them. Health and calendar data are never sold or used for advertising.")
                    Text("With the Apple Watch app installed, this iPhone sends the latest shown values, their age, your Today arrangement, units, and the rounded weather location straight to your paired watch. The watch fetches weather itself. Disconnecting or deleting data here also clears the watch the next time the two connect.")
                    Text("The UV alert is off until you turn it on. It is planned on this iPhone from the saved forecast, without a server.")
                }
                Section("Your controls") {
                    Text("Choose exactly which calendars and reminder lists are read, and whether titles appear. Titles are hidden by default. Reminders are never changed. Each Home Screen widget uses a layout you design and its own privacy mode; Lock Screen widgets have their own metric and privacy mode. Discreet widgets hide health values and event titles, including from accessibility labels.")
                    Text("Disconnect stops use of a source and clears its cached values. Saved Oura credentials are removed and Oura access is revoked where possible, and the result is reported. Delete local data also clears cached values, layouts and their background photos, the weather location, connection state, and preferences. These actions do not delete records from Apple Health, Oura, or your calendar accounts. Revoke device permissions in iOS Settings and review Oura authorization in your Oura account settings.")
                }
                Section("Widget freshness") {
                    Text("Widgets show the last successfully fetched data and its age in minutes. Tap the refresh tile to update. iOS decides when widgets reload in the background. Between reloads, weather tiles move to the next hour from the saved forecast, and Apple Health can wake the app when new steps, workouts, or sleep arrive.")
                    Text("Tapping a tile opens Readout, which hands calendar tiles to Calendar and health tiles to Apple Health. The link names only the tile, never its value.")
                }
            }
            .navigationTitle("Privacy policy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
