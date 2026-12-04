import SwiftUI

/// Top-level tabs (docs/sdd.md §9, ADR-014, ADR-016).
enum MainTab: Hashable {
    case dashboard
    case network
    case repos
}

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var showManageRepos = false
    @State private var tab: MainTab = .dashboard

    private var reposNeedingAttention: Int { appState.reposNeedingAttention }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                Picker("", selection: $tab) {
                    Text("Dashboard").tag(MainTab.dashboard)
                    if appState.config.network.enabled {
                        Text("Network").tag(MainTab.network)
                    }
                    Text(reposNeedingAttention > 0 ? "Repos (\(reposNeedingAttention))" : "Repos")
                        .tag(MainTab.repos)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
            }

            if let configLoadError = appState.configLoadError {
                Text("Config error: \(configLoadError) — using defaults")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            switch tab {
            case .network where appState.config.network.enabled:
                NetworkView()
            case .repos:
                ScrollView {
                    RepoListView(showManageRepos: $showManageRepos)
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        NowPanelView()
                        WeatherView()
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 760, idealWidth: 920, minHeight: 480, idealHeight: 520)
        .sheet(isPresented: $showManageRepos) {
            ManageReposView()
                .environmentObject(appState)
        }
        .onAppear {
            appState.start()
        }
    }
}
