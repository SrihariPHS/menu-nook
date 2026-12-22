/// Every tool in display order.
/// To add a tool: copy `Tools/_Template`, rename the type and its `id`, then add it here.
enum Registry {
    static func makeTools() -> [any NookTool] {
        let shared: [any NookTool] = [TimerTool(), BookTool(), PlanTool(), SpeakTool(), WisdomTool(), MirrorTool(), ClipboardTool(), StatsTool(), AwakeTool(), FloatTool(), FeedsTool(), InboxTool(), FlickTool(), MiniCastTool(), CleanTool()]
        #if PORT
        return shared // Windows keeps its own icons out of the way
        #else
        return shared + [MenuBarTool()]
        #endif
    }
}
