#if os(macOS)
import SwiftUI
import AudioQCCore

@main
struct AudioQCApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environmentObject(model)
                .frame(width: 440)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Window("AudioQC", id: "main") {
            MainWindowView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 640)
        }

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.isRunning, let m = model.meter, m.shortTermLUFS.isFinite {
            let warn = m.truePeakRecentDBTP > model.target.truePeakMaxDBTP || m.isSilent
            Text(String(format: "%@%.1f LU", warn ? "⚠︎ " : "", m.shortTermLUFS))
                .monospacedDigit()
        } else {
            Image(systemName: model.isRunning ? "waveform" : "waveform.badge.magnifyingglass")
        }
    }
}
#endif
