import SwiftUI

struct AdditionalSettingsPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions

    var body: some View {
        SettingsCardPane {
            SettingsCard {
                SettingsCardRow { Text("Privacy") } trailing: { Button("Privacy Settings…") { nav.show(.privacy) } }
                SettingsCardDivider()
                SettingsCardRow { Text("Extensions") } trailing: { Button("Extension Settings…") { nav.show(.extensions) } }
            }
            DisclosureGroup("More app icons") {
                IconPane(additional: true).settingsNested()
            }
            .padding(.top, 14)
            AdditionalProfileSettings(nav: nav, actions: actions).padding(.top, 14)
            SystemIntegrationSettings()
            TabsPane().settingsNested().padding(.top, 20)
            AdditionalLinkSettings()
            AdditionalBrowserSettings(actions: actions)
            SettingsHeader("Performance").padding(.top, 20)
            PerformancePane(nav: nav, actions: actions).settingsNested()
        }
    }
}
