//
//  IPCCLockerApp.swift
//  IPCCLocker
//
//  Carrier Bundles file manager / permission locker built on the hotd0g
//  sandbox escape (https://github.com/lostfnm/hotd0g, GPL-3.0).
//

import SwiftUI

@main
struct IPCCLockerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
    }
}
