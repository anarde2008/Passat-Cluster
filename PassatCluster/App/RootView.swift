import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    private var coverBinding: Binding<Bool> {
        Binding(
            get: { model.showConnectSheet || model.showProbe },
            set: { newValue in
                if !newValue {
                    model.showConnectSheet = false
                    model.showProbe = false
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
