//
//  OverseerFrontDoor.swift
//  Sentient OS macOS
//
//  Which page the main window opens to: the Starchart (the default, where you Ask the Overseer)
//  or the classic view (Sentient OS's own Home, left as it is so upstream merges stay clean).
//  Launch and reopening the window from the Dock or menu bar land here; everything that opens
//  Home on purpose (Sidekick's transcript, update notices) still does. Settings → Sidekick.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import Foundation

nonisolated enum OverseerFrontDoor: String, CaseIterable, Identifiable, Sendable {
    case starchart, classic

    static let key = "overseer.frontDoor"
    var id: Self { self }

    static var current: Self {
        UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .starchart
    }

    var title: String {
        switch self {
        case .starchart: "Starchart"
        case .classic: "Classic view"
        }
    }

    @MainActor var page: MainNavigation.Page { self == .starchart ? .knowledge : .home }
}
