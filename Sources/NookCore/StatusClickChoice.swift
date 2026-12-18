import Foundation

/// What a click on the menu bar icon does.
public enum StatusClickChoice: String, CaseIterable, Identifiable {
    case quick, both, folder, icons

    public var id: String { rawValue }

    public enum Action: Equatable {
        case quick, folder, icons, allIcons
    }

    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .quick
    }

    public func action(hiding: Bool, shift: Bool = false, option: Bool = false) -> Action {
        if hiding && option { return .allIcons }
        if shift { return self == .quick ? .folder : .quick }
        if self == .icons && hiding { return .icons }
        return self == .quick ? .quick : .folder
    }
}
