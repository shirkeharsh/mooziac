package app.mooziac.core.data

/**
 * LastWave-parity Android theming primitives:
 * - Decoupled brightness mode (`SYSTEM` / `LIGHT` / `DARK`) + independent `AMOLED` toggle
 * - Accent engine (`DYNAMIC` Material You, `MONOCHROME`, `MANUAL` hex + curated presets)
 * - Optional Liquid Glass nav style variants
 */
enum class BaseThemeMode(val id: String, val title: String) {
    SYSTEM("system", "Follow System"),
    LIGHT("light", "Light"),
    DARK("dark", "Dark");

    companion object {
        fun fromId(id: String?): BaseThemeMode = entries.firstOrNull { it.id == id } ?: SYSTEM
    }
}

enum class AccentMode(val id: String, val title: String) {
    DYNAMIC("dynamic", "Material You"),
    MONOCHROME("monochrome", "Monochrome"),
    MANUAL("manual", "Custom Accent");

    companion object {
        fun fromId(id: String?): AccentMode = entries.firstOrNull { it.id == id } ?: DYNAMIC
    }
}

data class AccentPreset(val name: String, val hex: String) {
    companion object {
        val curated: List<AccentPreset> = listOf(
            AccentPreset("Crimson", "#FA4059"),
            AccentPreset("Violet", "#7C4DFF"),
            AccentPreset("Ocean", "#2196C6"),
            AccentPreset("Sage", "#6B9E6B"),
            AccentPreset("Amber", "#E0A030"),
            AccentPreset("Rose", "#E0507A"),
            AccentPreset("Vanilla Gold", "#D9BD82"),
        )
    }
}

enum class NavBarStyle(val id: String, val title: String) {
    STANDARD("standard", "Standard Tabs"),
    MD3_DOCK("md3_dock", "Floating MD3 Dock"),
    LIQUID_GLASS("liquid_glass", "Liquid Glass Tabs"),
    HIDDEN("hidden", "Hidden");

    companion object {
        fun fromId(id: String?): NavBarStyle = entries.firstOrNull { it.id == id } ?: STANDARD
    }
}
