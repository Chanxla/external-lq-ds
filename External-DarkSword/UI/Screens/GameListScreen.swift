//
//  GameListScreen.swift
//  External-DarkSword
//
//  Created by Le Tien Dat on 8/28/26.
//

import Combine
import SwiftUI

struct GameListScreen: View {
    @ObservedObject var manager: DarkSwordManager
    let palette: AppPalette
    let language: AppLanguage
    @State private var isShowingLaunchAlert = false
    @State private var launchAlertMessage = ""
    @State private var isWaitingForGameActionResult = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common)
        .autoconnect()

    var body: some View {
        let _ = manager.gameStatusVersion
        let game = manager.aovGameStatus()

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(AppStrings.gamesTitle(language))
                    .font(.system(size: 28, weight: .black))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 22)
                    .padding(.top, 28)

                if manager.isDebug {
                    DebugKernelPanel(
                        manager: manager,
                        palette: palette,
                        language: language
                    )
                    .padding(.horizontal, 22)
                }

                Button {
                    isWaitingForGameActionResult = true
                    manager.openAoVAndConnect()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        showLaunchErrorIfNeeded()
                    }
                } label: {
                    GameCard(
                        game: game,
                        statusText: AppStrings.gameCellStatus(
                            manager.aovGameCellStatus,
                            language: language
                        ),
                        isBusy: manager.isBusy,
                        palette: palette
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Safe Mode & Overlay")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(palette.primaryText)

                    Toggle(isOn: $manager.aovReadOnlySafeMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Read-Only ESP (Khóa ghi RAM)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText)
                            Text("Tắt HackMap & Cam cao — chỉ đọc bộ nhớ")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                        }
                    }

                    Toggle(isOn: $manager.aovPureExternalMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pure External (0 WKWebView trong game)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText)
                            Text("Bật: WebSocket thuần (:17391) • Tắt: WKWebView bọc UITextField chống chụp")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                        }
                    }

                    Toggle(isOn: $manager.aovESPEnabled) {
                        Text("ESP Overlay")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                    }

                    if manager.aovPureExternalMode {
                        Text("WebSocket: ws://<iPhone-IP>:\(OverlayWebSocketServer.shared().port == 0 ? 17391 : Int(OverlayWebSocketServer.shared().port)) • Clients: \(manager.overlaySocketClientCount)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(palette.secondaryText)
                    }
                }
                .padding(14)
                .background(palette.secondaryText.opacity(0.08))
                .cornerRadius(14)
                .padding(.horizontal, 18)

                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        AppStrings.aovStatus(
                            manager.aovStatus,
                            language: language
                        )
                    )
                    .font(
                        .system(.footnote, design: .monospaced).weight(.bold)
                    )
                    .foregroundColor(palette.secondaryText)

                    if !manager.remoteError.isEmpty {
                        Text(manager.remoteError)
                            .font(.footnote)
                            .foregroundColor(.red.opacity(0.92))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, manager.remoteConnected ? 96 : 42)
            }
        }
        .scrollIndicators(.visible)
        .alert(
            AppStrings.gameLaunchFailureTitle(language),
            isPresented: $isShowingLaunchAlert
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(launchAlertMessage)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if manager.remoteConnected {
                    Button(action: manager.disconnectRemoteCall) {
                        Label(
                            AppStrings.disconnectAction(language),
                            systemImage: "xmark.circle.fill"
                        )
                        .font(.system(size: 16, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                    }
                    .buttonStyle(DisconnectButtonStyle(palette: palette))
                    .disabled(manager.isBusy)
                    .padding(.horizontal, 24)
                }

                DeveloperFooter(palette: palette)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 12)
            .background(palette.background)
        }
        .onReceive(timer) { _ in
            manager.refreshGameStatuses()
        }
        .onChange(of: manager.remoteError) { _, _ in
            showLaunchErrorIfNeeded()
        }
        .onChange(of: manager.remoteConnected) { _, connected in
            if connected {
                isWaitingForGameActionResult = false
            }
        }
    }

    private func showLaunchErrorIfNeeded() {
        guard isWaitingForGameActionResult else { return }
        guard !manager.remoteError.isEmpty else { return }
        launchAlertMessage = AppStrings.gameLaunchDetails(
            error: manager.remoteError,
            bundleIdentifier: manager.aovBundleIdentifier,
            process: manager.aovProcess,
            status: manager.aovStatus,
            language: language
        )
        isWaitingForGameActionResult = false
        isShowingLaunchAlert = true
    }
}
