#if !canImport(Darwin)
import AppKit

/// Settings are kept in Nook's own folder: see `PortUI/Defaults.swift`.
typealias UserDefaults = NookDefaults
#endif
