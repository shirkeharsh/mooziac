package app.mooziac.core.data

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.annotation.DrawableRes
import app.mooziac.R

enum class AppIconStyle(
    val id: String,
    val title: String,
    val description: String,
    val aliasClassName: String,
    @DrawableRes val previewRes: Int,
) {
    GLASS(
        id = "glass",
        title = "Glass",
        description = "Default filled red glass",
        aliasClassName = "app.mooziac.MainActivityAliasDefault",
        previewRes = R.drawable.app_icon_preview_glass,
    ),
    NEON(
        id = "neon",
        title = "Neon",
        description = "Glowing outline infinity",
        aliasClassName = "app.mooziac.MainActivityAliasNeon",
        previewRes = R.drawable.app_icon_preview_neon,
    ),
    RIBBON(
        id = "ribbon",
        title = "Ribbon",
        description = "3D coral waveform loop",
        aliasClassName = "app.mooziac.MainActivityAliasRibbon",
        previewRes = R.drawable.app_icon_preview_ribbon,
    ),
    BLUEPRINT(
        id = "blueprint",
        title = "Blueprint",
        description = "Studio wireframe grid",
        aliasClassName = "app.mooziac.MainActivityAliasBlueprint",
        previewRes = R.drawable.app_icon_preview_blueprint,
    ),
    PAPER(
        id = "paper",
        title = "Paper",
        description = "Clean pearl light icon",
        aliasClassName = "app.mooziac.MainActivityAliasPaper",
        previewRes = R.drawable.app_icon_preview_paper,
    ),
    BLOOD(
        id = "blood",
        title = "Blood Red",
        description = "Deep crimson glow",
        aliasClassName = "app.mooziac.MainActivityAliasBlood",
        previewRes = R.drawable.app_icon_preview_blood,
    ),
    CHROME(
        id = "chrome",
        title = "Chrome",
        description = "Liquid silver on black",
        aliasClassName = "app.mooziac.MainActivityAliasChrome",
        previewRes = R.drawable.app_icon_preview_chrome,
    ),
    MIDNIGHT(
        id = "midnight",
        title = "Midnight",
        description = "Electric indigo neon",
        aliasClassName = "app.mooziac.MainActivityAliasMidnight",
        previewRes = R.drawable.app_icon_preview_midnight,
    ),
    GOLD(
        id = "gold",
        title = "Gold",
        description = "Warm champagne metallic",
        aliasClassName = "app.mooziac.MainActivityAliasGold",
        previewRes = R.drawable.app_icon_preview_gold,
    );

    companion object {
        fun fromId(id: String?): AppIconStyle = entries.firstOrNull { it.id == id } ?: GLASS
    }
}

object AppIconManager {
    fun apply(context: Context, style: AppIconStyle) {
        val pm = context.packageManager
        val pkg = context.packageName
        // Enable the target alias first so Android always retains a valid launcher entry.
        val targetComponent = ComponentName(pkg, style.aliasClassName)
        pm.setComponentEnabledSetting(
            targetComponent,
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for (candidate in AppIconStyle.entries) {
            if (candidate == style) continue
            pm.setComponentEnabledSetting(
                ComponentName(pkg, candidate.aliasClassName),
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
    }

    fun ensureActive(context: Context) {
        val pm = context.packageManager
        val pkg = context.packageName
        val hasEnabled = AppIconStyle.entries.any { candidate ->
            val state = pm.getComponentEnabledSetting(ComponentName(pkg, candidate.aliasClassName))
            state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && candidate == AppIconStyle.GLASS)
        }
        if (!hasEnabled) {
            apply(context, AppIconStyle.GLASS)
        }
    }

    fun current(context: Context): AppIconStyle {
        val pm = context.packageManager
        val pkg = context.packageName
        for (candidate in AppIconStyle.entries) {
            val state = pm.getComponentEnabledSetting(ComponentName(pkg, candidate.aliasClassName))
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return candidate
        }
        return AppIconStyle.GLASS
    }
}
