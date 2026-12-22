/** The visitor's computer, so its own download comes first. */
export const onWindows = typeof navigator !== "undefined" && /Win/i.test(navigator.platform)
