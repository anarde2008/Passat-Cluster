import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    private var coverBinding: Binding<Bool> {
        Binding(
            get: { model.showConnectSheet || model.showProbe || model.showSettings },
            set: { newValue in
                if !newValue {
                    model.showConnectSheet = false
                    model.showProbe = false
                    model.showSettings = false
                }
            }
        )
    }

    var body: some View {
        DashboardView()
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .preferredColorScheme(.dark)
            .background(Color.black.ignoresSafeArea())
            .fullScreenCover(isPresented: coverBinding) {
                if model.showProbe {
                    ProbeView()
                        .environmentObject(model)
                } else if model.showSettings {
                    SettingsView()
                        .environmentObject(model)
                } else {
                    ConnectSheet()
                        .environmentObject(model)
                }
            }
            .onAppear {
                model.onAppear()
            }
    }
}
