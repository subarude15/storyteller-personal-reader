//
//  LockScreenControlsPreference.swift
//  SilveranKit
//
//  User preference controlling whether Lock Screen / Control Center / remote
//  skip forward, skip back, and timeline scrub commands are exposed. Disabled
//  by default so accidental pocket/lock-screen touches cannot lose progress.
//
//  SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

public enum LockScreenControlsPreference {
    public static let userDefaultsKey = "punkRally.lockScreenSeekControlsEnabled"

    public static func isSeekAndSkipEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: userDefaultsKey) as? Bool ?? false
    }

    public static var isSeekAndSkipEnabled: Bool {
        isSeekAndSkipEnabled()
    }

    public static func setSeekAndSkipEnabled(
        _ enabled: Bool,
        in defaults: UserDefaults = .standard
    ) {
        defaults.set(enabled, forKey: userDefaultsKey)
    }
}
