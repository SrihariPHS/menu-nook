/// The state shown for Flick in Nook's connected-app card.
public enum FlickConnectionState: Equatable, Sendable {
    case waiting, on, old
}

/// A Flick is connected only after its socket handshake has completed.
public func flickConnectionState(isOn: Bool, isOld: Bool, isSettingUp: Bool) -> FlickConnectionState {
    if isOld { return .old }
    if isSettingUp || !isOn { return .waiting }
    return .on
}
