package app.mooziac.ui.screens

import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.ui.layout.ContentScale
import coil3.compose.AsyncImage
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.Brush
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.TextFields
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Update
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import app.mooziac.ui.chrome.rememberJamActions
import app.mooziac.ui.theme.mooziacSwitchColors
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.material.icons.rounded.BatterySaver
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material.icons.rounded.Videocam
import app.mooziac.core.sync.SyncGroup
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.BuildConfig
import app.mooziac.core.data.IntegrationFlags
import app.mooziac.core.data.PlaybackPrefs
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.core.data.LyricsStyle
import app.mooziac.ui.player.lyricTypography
import androidx.compose.material.icons.rounded.Lyrics
import app.mooziac.core.data.ProgressBarStyle
import app.mooziac.core.data.ProgressBarVisibility
import app.mooziac.core.data.ThemeSettings
import app.mooziac.ui.player.PlayPauseButton
import app.mooziac.ui.player.ProgressTrack
import app.mooziac.ui.player.SkipTrackButton
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.nowPlayingThemeStyle
import app.mooziac.core.update.UpdateState
import app.mooziac.ui.chrome.GoogleSignInDialog
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.AppTextFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.PlayerThemePicker
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.ui.theme.ThemePreviewSwatch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.IconButton
import androidx.compose.runtime.saveable.rememberSaveable
import app.mooziac.core.data.AudioQuality
import app.mooziac.core.data.HomeVideoQuality
import app.mooziac.core.download.DownloadFormat
import app.mooziac.core.download.DownloadUsage
import app.mooziac.core.download.downloadUsage

@Composable
internal fun SettingsScreen(
    initialPage: SettingsPage? = null,
    graph: AppGraph,
    bottomInsetPadding: Dp,
    onBack: () -> Unit,
    handleBack: Boolean = true,
    onOpenJam: () -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val tokens = LocalMooziacTokens.current

    val theme by graph.prefs.themeFlow.collectAsState(initial = ThemeSettings())
    val playbackPrefs by graph.prefs.playbackFlow.collectAsState(initial = PlaybackPrefs())
    val integrations by graph.prefs.integrationFlagsFlow.collectAsState(initial = IntegrationFlags())
    val isGoogleSignedIn by graph.prefs.googleSignedInFlow.collectAsState()
    var page by rememberSaveable { mutableStateOf<SettingsPage?>(initialPage) }
    var query by rememberSaveable { mutableStateOf("") }
    val back: () -> Unit = {
        when {
            page != null -> page = null
            query.isNotEmpty() -> query = ""
            else -> onBack()
        }
    }
    BackHandler(handleBack && (page != null || query.isNotEmpty()), back)
    val jamSnap by graph.jamClient.snapshot.collectAsState()
    val jam = rememberJamActions(graph, onRoomRequested = onOpenJam)
    val lowPower by graph.prefs.lowPower.collectAsState()
    val sync by graph.accountSync.state.collectAsState()
    var showGroups by rememberSaveable { mutableStateOf(false) }
    val autoUpdate by graph.prefs.autoUpdateFlow.collectAsState(initial = true)
    val updateState by graph.updater.state.collectAsState()

    var showGoogleSignIn by remember { mutableStateOf(false) }
    var showJamJoinDialog by remember { mutableStateOf(false) }
    var pendingLastFmToken by remember { mutableStateOf<String?>(null) }
    var showLbDialog by remember { mutableStateOf(false) }
    var showDiscordDialog by remember { mutableStateOf(false) }
    var progressPicker by remember { mutableStateOf<ProgressPicker?>(null) }
    var showFontPicker by rememberSaveable { mutableStateOf(false) }
    var showAppThemePicker by remember { mutableStateOf(false) }
    var showThemePicker by remember { mutableStateOf(false) }
    var showCrossfadePicker by remember { mutableStateOf(false) }
    var showLaunchTabPicker by remember { mutableStateOf(false) }

    val switchColors = mooziacSwitchColors(tokens)

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = tokens.textPrimary,
        unfocusedTextColor = tokens.textPrimary,
        focusedLabelColor = tokens.accent,
        unfocusedLabelColor = tokens.textSecondary,
        cursorColor = tokens.accent,
        focusedBorderColor = tokens.accent,
        unfocusedBorderColor = tokens.fieldBorder,
        focusedContainerColor = tokens.fieldFill,
        unfocusedContainerColor = tokens.fieldFill,
    )

    Crossfade(page, animationSpec = tween(if (lowPower) 0 else 175), label = "Settings") { section ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().statusBarsPadding().imePadding().padding(horizontal = 16.dp),
            contentPadding = PaddingValues(top = 6.dp, bottom = bottomInsetPadding + 12.dp),
        ) {
            item {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = back) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back", tint = tokens.textPrimary)
                    }
                    Text(
                        section?.title ?: "Settings", modifier = Modifier.weight(1f),
                        color = tokens.textPrimary, fontFamily = AppDisplayFontFamily,
                        fontSize = if (section == null) 26.sp else 21.sp, fontWeight = FontWeight.Bold,
                    )
                }
            }
            if (section == null) {
                item {
                    var searchFocused by remember { mutableStateOf(false) }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 8.dp)
                            .height(42.dp)
                            .clip(CircleShape)
                            .background(tokens.fieldFill)
                            .border(
                                width = if (searchFocused) 1.dp else 0.75.dp,
                                color = if (searchFocused) tokens.accent else tokens.fieldBorder,
                                shape = CircleShape,
                            )
                            .padding(horizontal = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Search,
                            contentDescription = null,
                            tint = if (searchFocused) tokens.accent else tokens.textSecondary,
                            modifier = Modifier.size(18.dp),
                        )
                        Box(
                            modifier = Modifier.weight(1f),
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            if (query.isEmpty()) {
                                Text(
                                    text = "Search settings",
                                    color = tokens.textTertiary,
                                    fontSize = 14.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            BasicTextField(
                                value = query,
                                onValueChange = { query = it },
                                singleLine = true,
                                textStyle = TextStyle(
                                    fontFamily = AppTextFontFamily,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = tokens.textPrimary,
                                ),
                                cursorBrush = SolidColor(tokens.accent),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .onFocusChanged { searchFocused = it.isFocused },
                            )
                        }
                        if (query.isNotEmpty()) {
                            Icon(
                                imageVector = Icons.Rounded.Close,
                                contentDescription = "Clear search",
                                tint = tokens.textSecondary,
                                modifier = Modifier
                                    .size(18.dp)
                                    .clip(CircleShape)
                                    .clickable { query = "" },
                            )
                        }
                    }
                }
                item {
                    SettingsIndex(query) { target ->
                        showGroups = target == SettingsPage.ACCOUNT && query.isNotBlank()
                        page = target
                    }
                }
            }
            if (section == null && query.isBlank()) item { SettingsFooter() }
            if (section == SettingsPage.ACCOUNT) item {
                SettingsSection(title = "Account") {
                    if (isGoogleSignedIn && !sync.accountAvatarUrl.isNullOrBlank()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            AsyncImage(
                                model = sync.accountAvatarUrl,
                                contentDescription = "Account profile picture",
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(tokens.fieldFill),
                            )
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = sync.accountName?.takeIf { it.isNotBlank() } ?: "Google / YouTube Music",
                                    color = tokens.textPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = "Signed in",
                                    color = tokens.textSecondary,
                                    fontSize = 12.5.sp,
                                )
                            }
                            SettingsTextAction("Sign Out", SettingsDestructive) {
                                graph.changeAccount(null)
                                CookieManager.getInstance().removeAllCookies(null)
                            }
                        }
                    } else {
                        SettingsRow(
                            icon = Icons.Rounded.AccountCircle,
                            title = "Google / YouTube Music",
                            subtitle = if (isGoogleSignedIn) (sync.accountName?.takeIf { it.isNotBlank() } ?: "Signed in") else if (sync.auto) "Sign in to sync your library and recent history" else "Plays without login",
                            trailing = {
                                if (!isGoogleSignedIn) {
                                    SettingsTextAction("Sign In", tokens.accent) { showGoogleSignIn = true }
                                } else {
                                    SettingsTextAction("Sign Out", SettingsDestructive) {
                                        graph.changeAccount(null)
                                        CookieManager.getInstance().removeAllCookies(null)
                                    }
                                }
                            },
                        )
                    }
                }
            }

            if (section == SettingsPage.PRIVACY) item {
                val tabLabel = when (playbackPrefs.defaultLaunchTab) {
                    "LAST" -> "Last opened"
                    "HOME" -> "Home"
                    "SEARCH" -> "Search"
                    "LIBRARY" -> "Library"
                    else -> "For You"
                }
                SettingsSection(title = "Library & Privacy") {
                    SettingsRow(
                        icon = Icons.Rounded.PlayCircle,
                        title = "Default Launch Tab",
                        subtitle = tabLabel,
                        onClick = { showLaunchTabPicker = true },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Visibility,
                        title = "Private Session",
                        subtitle = "Pause watch history and scrobbling",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.privateSession,
                                onCheckedChange = { scope.launch { graph.prefs.setPrivateSession(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Tune,
                        title = "Explicit Content Filter",
                        subtitle = "Skip tracks marked explicit",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.explicitFilter,
                                onCheckedChange = { scope.launch { graph.prefs.setExplicitFilter(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                }
            }

            if (section == SettingsPage.ACCOUNT && isGoogleSignedIn) item {
                SettingsSection(title = "YouTube Sync") {
                    SettingsRow(
                        icon = Icons.Rounded.Update, title = "Auto-sync",
                        subtitle = if (lowPower && sync.auto) "Paused in Low Power Mode"
                            else "Import account data every 6 hours. Local playlists stay private.",
                    ) {
                        Switch(checked = sync.auto, onCheckedChange = { graph.accountSync.configure(auto = it) }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.Wifi, title = "Wi-Fi only") {
                        Switch(checked = sync.wifi, onCheckedChange = { graph.accountSync.configure(wifi = it) }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.Tune, title = "What to sync",
                        onClick = { showGroups = !showGroups }) {
                        SettingsValueChevron(sync.groups.size.toString())
                    }
                    if (showGroups) SyncGroup.entries.forEach { group ->
                        SettingsDivider()
                        SettingsRow(icon = Icons.Rounded.LibraryMusic, title = group.label,
                            subtitle = if (group == SyncGroup.LIKES || group == SyncGroup.VIDEOS)
                                "Also sends likes and unlikes to YouTube" else null) {
                            Switch(checked = group in sync.groups, colors = switchColors, onCheckedChange = { selected ->
                                graph.accountSync.configure(groups = if (selected) sync.groups + group else sync.groups - group)
                            })
                        }
                    }
                    SettingsDivider()
                    val last = if (sync.lastSuccess == 0L) "No complete sync yet"
                        else "Last synced " + java.text.DateFormat.getDateTimeInstance(
                            java.text.DateFormat.SHORT, java.text.DateFormat.SHORT,
                        ).format(java.util.Date(sync.lastSuccess))
                    SettingsRow(icon = Icons.Rounded.SystemUpdate, title = "Sync status",
                        subtitle = if (sync.groups.isEmpty()) "Select a category" else listOf(sync.message, last)
                            .filter { it.isNotBlank() }.joinToString(" · ")) {
                        if (!sync.running && !sync.queued && sync.groups.isNotEmpty()) {
                            SettingsTextAction("Sync now", tokens.accent) { graph.accountSync.syncNow() }
                        }
                    }
                }
            }

            if (section == SettingsPage.SPACES) item { SpacesSettings(graph) }
            if (section == SettingsPage.PERFORMANCE) item {
                val mediaOptions by graph.media.options.collectAsState()
                val pm = context.getSystemService(android.os.PowerManager::class.java)
                val unrestricted = pm?.isIgnoringBatteryOptimizations(context.packageName) == true
                SettingsSection(title = "Performance") {
                    SettingsRow(icon = Icons.Rounded.BatterySaver, title = "Low Power Mode",
                        subtitle = "Reduces motion and polling, pauses previews and auto-sync") {
                        Switch(checked = lowPower, onCheckedChange = graph.accountSync::setLowPower, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.BatterySaver, title = "Data Saver",
                        subtitle = "Reduces audio and Home video data use") {
                        Switch(checked = mediaOptions.dataSaver, onCheckedChange = { graph.media.update { copy(dataSaver = it) } }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.BatterySaver,
                        title = "Battery Optimization",
                        subtitle = if (unrestricted) "Unrestricted (recommended for locked playback)" else "Tap to allow unrestricted background use",
                        onClick = {
                            val pkgUri = android.net.Uri.parse("package:${context.packageName}")
                            val opened = if (!unrestricted) {
                                runCatching {
                                    context.startActivity(
                                        android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkgUri)
                                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                                    )
                                    true
                                }.getOrDefault(false)
                            } else false
                            if (!opened) {
                                runCatching {
                                    context.startActivity(
                                        android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri)
                                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                                    )
                                }
                            }
                        },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Visibility,
                        title = "Keep Screen On",
                        subtitle = "Prevent screen sleep while Now Playing is open",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.keepScreenOn,
                                onCheckedChange = { scope.launch { graph.prefs.setKeepScreenOn(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                }
            }

            if (section == SettingsPage.APPEARANCE) item {
                val playerState by graph.player.displayState.collectAsState()
                val headerMedia by graph.media.options.collectAsState()
                SettingsSection(title = "Theme & Display") {
                    SettingsRow(
                        icon = Icons.Rounded.Palette,
                        title = "App Theme",
                        subtitle = theme.themeMode.title,
                        onClick = { showAppThemePicker = true },
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AppThemePreviewSwatch(
                                    mode = theme.themeMode,
                                    meshColors = playerState.meshColors,
                                    modifier = Modifier.size(24.dp),
                                )
                                SettingsChevron()
                            }
                        },
                    )
                    SettingsRow(Icons.Rounded.TextFields, "App Font", theme.appFont.title,
                        onClick = { showFontPicker = true }, trailing = { SettingsChevron() })
                    SettingsRow(Icons.Rounded.Videocam, "Show YouTube icon", "Show the YouTube mode shortcut on For You") {
                        Switch(headerMedia.showHeaderYouTube, { graph.media.update { copy(showHeaderYouTube = it) } }, colors = switchColors)
                    }
                }
                SettingsSection(title = "Now Playing") {
                    SettingsRow(
                        icon = Icons.Rounded.Brush,
                        title = "Player Themes",
                        subtitle = theme.nowPlayingTheme.title,
                        onClick = { showThemePicker = true },
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                ThemePreviewSwatch(
                                    theme = theme.nowPlayingTheme,
                                    modifier = Modifier.size(24.dp),
                                )
                                SettingsChevron()
                            }
                        },
                    )
                    SettingsDivider()
                    LyricsStyleRow(theme.lyricsStyle) { style ->
                        scope.launch { graph.prefs.setLyricsStyle(style) }
                    }
                    SettingsDivider()
                    ButtonAnimationRow(theme.buttonAnimation) { animation ->
                        scope.launch { graph.prefs.setButtonAnimation(animation) }
                    }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Tune,
                        title = "Progress Bar Style",
                        subtitle = theme.progressStyle.title,
                        onClick = { progressPicker = ProgressPicker.STYLE },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Visibility,
                        title = "Progress Bar Visibility",
                        subtitle = theme.progressVisibility.title,
                        onClick = { progressPicker = ProgressPicker.VISIBILITY },
                        trailing = { SettingsChevron() },
                    )
                }
            }

            if (section == SettingsPage.AUDIO) item {
                StreamingSettings(graph)
                SettingsSection(title = "Playback") {
                    SettingsRow(Icons.Rounded.GraphicEq, "Equalizer",
                        subtitle = "10-Band & System",
                        onClick = { showEqualizer = true }) { SettingsChevron() }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.FastForward,
                        title = "SponsorBlock",
                        subtitle = "Auto-skip sponsors & non-music parts",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.sponsorBlockEnabled,
                                onCheckedChange = { scope.launch { graph.prefs.setSponsorBlock(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.GraphicEq,
                        title = "Skip Silence",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.skipSilence,
                                onCheckedChange = { scope.launch { graph.prefs.setSkipSilence(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Tune,
                        title = "Crossfade",
                        subtitle = if (playbackPrefs.crossfadeSec == 0) "Off" else "${playbackPrefs.crossfadeSec}s smooth transition",
                        onClick = { showCrossfadePicker = true },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.PlayCircle,
                        title = "Autoplay Similar Songs",
                        subtitle = "Continue with radio when queue finishes",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.autoplayEnabled,
                                onCheckedChange = { scope.launch { graph.prefs.setAutoplayEnabled(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.MusicNote,
                        title = "Gapless Playback",
                        subtitle = "Eliminate silence between consecutive tracks",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.gaplessPlayback,
                                onCheckedChange = { scope.launch { graph.prefs.setGaplessPlayback(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.GraphicEq,
                        title = "Volume Normalization",
                        subtitle = "Balance loudness across tracks",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.volumeNormalization,
                                onCheckedChange = { scope.launch { graph.prefs.setVolumeNormalization(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    var cacheBytes by remember {
                        mutableStateOf(
                            context.cacheDir.walkTopDown().filter { it.isFile }.sumOf { it.length() },
                        )
                    }
                    SettingsRow(
                        icon = Icons.Rounded.DeleteOutline,
                        title = "Clear App Cache",
                        subtitle = "${cacheBytes / (1024L * 1024L)} MB used",
                        onClick = {
                            context.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
                            cacheBytes = 0L
                            Toast.makeText(context, "Cache cleared", Toast.LENGTH_SHORT).show()
                        },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = "Background Playback",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.backgroundPlaybackEnabled,
                                onCheckedChange = { scope.launch { graph.prefs.setBackgroundPlayback(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                }
            }

            if (section == SettingsPage.CONTROLS) item {
                SettingsSection(title = "Controls & Touch") {
                    MooziTouchSettingsRow()
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = "Pause on Disconnect",
                        subtitle = "Pause playback when headphones unplug or disconnect",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.pauseOnDisconnect,
                                onCheckedChange = { scope.launch { graph.prefs.setPauseOnDisconnect(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = "Resume on Bluetooth",
                        subtitle = "Auto-resume when headphones or Bluetooth audio connect",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.resumeOnBluetooth,
                                onCheckedChange = { scope.launch { graph.prefs.setResumeOnBluetooth(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.LibraryMusic,
                        title = "Offline Mode",
                        subtitle = "Play only downloaded & cached tracks",
                        trailing = {
                            Switch(
                                checked = playbackPrefs.offlineMode,
                                onCheckedChange = { scope.launch { graph.prefs.setOfflineMode(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                }
            }

            if (section == SettingsPage.SOCIAL) item {
                SettingsSection(title = "Listen together") {
                    SettingsRow(
                        icon = Icons.Rounded.Person,
                        title = "Display Name",
                        onClick = jam.editName,
                        trailing = { SettingsValueChevron(jam.displayName.ifBlank { "Set name" }) },
                    )
                    SettingsDivider()
                    if (jamSnap.isConnected) {
                        SettingsRow(
                            icon = Icons.Rounded.Group,
                            title = "Lounge ${jamSnap.code}",
                            subtitle = "${jamSnap.participants.size} listening",
                            trailing = {
                                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                    SettingsTextAction("Open", tokens.accent) { onOpenJam() }
                                    SettingsTextAction("Leave", SettingsDestructive) { graph.jamClient.disconnect() }
                                }
                            },
                        )
                    } else {
                        SettingsRow(
                            icon = Icons.Rounded.Group,
                            title = "Start a Lounge",
                            subtitle = "Mac, Windows & Android",
                            onClick = jam.create,
                            trailing = { SettingsChevron() },
                        )
                        SettingsDivider()
                        SettingsRow(
                            icon = Icons.Rounded.Forum,
                            title = "Join a Lounge",
                            onClick = { showJamJoinDialog = true },
                            trailing = { SettingsChevron() },
                        )
                    }
                }
            }

            if (section == SettingsPage.SOCIAL) item {
                SettingsSection(title = "Scrobbling & Integrations") {
                    SettingsRow(
                        icon = Icons.Rounded.MusicNote,
                        title = "Last.fm",
                        subtitle = if (integrations.lastFmEnabled && integrations.lastFmUsername.isNotBlank()) {
                            integrations.lastFmUsername
                        } else {
                            "Scrobble played tracks"
                        },
                        trailing = {
                            if (pendingLastFmToken != null) {
                                SettingsTextAction("Finish", tokens.accent) {
                                    val tok = pendingLastFmToken
                                    if (tok != null) {
                                        scope.launch {
                                            val res = graph.scrobbleManager.completeLastFmSession(tok)
                                            pendingLastFmToken = null
                                            Toast.makeText(
                                                context,
                                                res.fold({ "Last.fm connected: $it" }, { it.message ?: "Auth pending" }),
                                                Toast.LENGTH_SHORT,
                                            ).show()
                                        }
                                    }
                                }
                            } else if (!integrations.lastFmEnabled) {
                                SettingsTextAction("Connect", tokens.accent) {
                                    scope.launch {
                                        val pair = graph.scrobbleManager.getLastFmAuthTokenAndUrl()
                                        if (pair != null) {
                                            pendingLastFmToken = pair.first
                                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(pair.second)))
                                        }
                                    }
                                }
                            } else {
                                Switch(
                                    checked = integrations.lastFmEnabled,
                                    onCheckedChange = { scope.launch { graph.prefs.setLastFm(it) } },
                                    colors = switchColors,
                                )
                            }
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.LibraryMusic,
                        title = "ListenBrainz",
                        onClick = { showLbDialog = true },
                        trailing = { SettingsValueChevron(if (integrations.listenBrainzEnabled) "On" else "Off") },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Forum,
                        title = "Discord Rich Presence",
                        onClick = { showDiscordDialog = true },
                        trailing = { SettingsValueChevron(if (integrations.discordEnabled) "On" else "Off") },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Group,
                        title = "Join Discord Server",
                        subtitle = "Community, releases & support",
                        onClick = {
                            scope.launch {
                                app.mooziac.core.discord.DiscordInviteResolver.openInvite(context, graph.httpClient)
                            }
                        },
                        trailing = { SettingsValueChevron("Open") },
                    )
                }
            }

            if (section == SettingsPage.STORAGE) item { DownloadSettings(graph) }

            if (section == SettingsPage.UPDATES && graph.updater.enabled) item {
                val updateSubtitle = when (val s = updateState) {
                    UpdateState.Idle -> "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})"
                    UpdateState.Checking -> "Checking for updates…"
                    is UpdateState.UpToDate -> "Up to date • ${s.currentVersion}"
                    is UpdateState.Available -> "Update available: ${s.release.versionName}"
                    is UpdateState.Downloading -> {
                        val pct = s.progress?.let { "${(it * 100).toInt()}%" } ?: "…"
                        "Downloading ${s.release.versionName} ($pct)"
                    }
                    is UpdateState.ReadyToInstall -> "Ready to install: ${s.release.versionName}"
                    is UpdateState.Error -> s.message
                }
                val onUpdateAction: () -> Unit = {
                    when (updateState) {
                        is UpdateState.Downloading -> graph.updater.showPromptIfAvailable()
                        else -> graph.updater.checkForUpdates(auto = false)
                    }
                }
                SettingsSection(title = "Updates") {
                    SettingsRow(
                        icon = Icons.Rounded.SystemUpdate,
                        title = "Auto Updates",
                        subtitle = "Check & download updates automatically",
                        trailing = {
                            Switch(
                                checked = autoUpdate,
                                onCheckedChange = { scope.launch { graph.prefs.setAutoUpdate(it) } },
                                colors = switchColors,
                            )
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Update,
                        title = "Check for Updates",
                        subtitle = updateSubtitle,
                        onClick = onUpdateAction,
                        trailing = {
                            when (val current = updateState) {
                                is UpdateState.Downloading -> if (current.showDialog) {
                                    Spacer(Modifier.size(26.dp))
                                } else {
                                    app.mooziac.ui.chrome.UpdatePulse(current.progress,
                                        Modifier.size(26.dp), compact = true)
                                }
                                UpdateState.Checking -> CircularProgressIndicator(
                                    modifier = Modifier.size(18.dp),
                                    strokeWidth = 2.dp,
                                    color = tokens.accent,
                                )
                                is UpdateState.ReadyToInstall -> SettingsTextAction("Install", tokens.accent, graph.updater::showPromptIfAvailable)
                                is UpdateState.Available -> SettingsTextAction("Update", tokens.accent, onUpdateAction)
                                else -> SettingsTextAction("Check", tokens.accent, onUpdateAction)
                            }
                        },
                    )
                }
            }
            if (section == SettingsPage.UPDATES) item {
                SettingsSection("About") {
                    SettingsRow(Icons.Rounded.MusicNote, context.getString(app.mooziac.R.string.app_name),
                        "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})") {}
                    if (!graph.updater.enabled) {
                        SettingsDivider()
                        SettingsRow(Icons.Rounded.Update, "Updates disabled",
                            "Debug builds cannot install production updates.") {}
                    }
                }
            }
            if (section == SettingsPage.UPDATES) item { SettingsFooter() }
        }
    }

    progressPicker?.let { picker ->
        val playerState by graph.player.displayState.collectAsState()
        ProgressPickerSheet(
            picker = picker,
            theme = theme,
            meshColors = playerState.meshColors,
            onStyle = { style -> scope.launch { graph.prefs.setProgressStyle(style) } },
            onVisibility = { visibility -> scope.launch { graph.prefs.setProgressVisibility(visibility) } },
            onDismiss = { progressPicker = null },
        )
    }

    if (showFontPicker) {
        AppFontPicker(graph.fonts, theme.appFont, choose = { font ->
            scope.launch { graph.prefs.setAppFont(font) }
            showFontPicker = false
        }, close = { showFontPicker = false })
    }
    if (showAppThemePicker) {
        val playerState by graph.player.displayState.collectAsState()
        AppThemePicker(
            activeMode = theme.themeMode,
            meshColors = playerState.meshColors,
            onSelectMode = { mode -> scope.launch { graph.prefs.setThemeMode(mode) } },
            onDismiss = { showAppThemePicker = false },
        )
    }
    if (showThemePicker) {
        val playerState by graph.player.displayState.collectAsState()
        PlayerThemePicker(
            activeTheme = theme.nowPlayingTheme,
            artworkUrl = playerState.currentTrack?.let { ArtworkUrl.highRes(it.artworkUrl, it.id, 480) },
            meshColors = playerState.meshColors,
            onSelectTheme = { chosen -> scope.launch { graph.prefs.setNowPlayingTheme(chosen) } },
            onDismiss = { showThemePicker = false },
        )
    }

    if (showCrossfadePicker) {
        val options = listOf(0, 2, 4, 6, 8, 10, 12)
        AlertDialog(
            onDismissRequest = { showCrossfadePicker = false },
            containerColor = tokens.dialogSurface,
            title = { Text("Crossfade Duration", color = tokens.textPrimary) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    options.forEach { sec ->
                        val selected = playbackPrefs.crossfadeSec == sec
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(if (selected) tokens.accent.copy(alpha = 0.14f) else Color.Transparent)
                                .clickable {
                                    scope.launch { graph.prefs.setCrossfadeSec(sec) }
                                    showCrossfadePicker = false
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                if (sec == 0) "Off" else "$sec seconds",
                                color = if (selected) tokens.accent else tokens.textPrimary,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.weight(1f),
                            )
                            if (selected) Icon(Icons.Rounded.Check, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showCrossfadePicker = false }) { Text("Close", color = tokens.accent) }
            },
        )
    }

    if (showLaunchTabPicker) {
        val tabs = listOf(
            "BROWSE" to "For You",
            "HOME" to "Home",
            "SEARCH" to "Search",
            "LIBRARY" to "Library",
            "LAST" to "Last opened",
        )
        AlertDialog(
            onDismissRequest = { showLaunchTabPicker = false },
            containerColor = tokens.dialogSurface,
            title = { Text("Default Launch Tab", color = tokens.textPrimary) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    tabs.forEach { (id, label) ->
                        val selected = playbackPrefs.defaultLaunchTab == id
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(if (selected) tokens.accent.copy(alpha = 0.14f) else Color.Transparent)
                                .clickable {
                                    scope.launch { graph.prefs.setDefaultLaunchTab(id) }
                                    showLaunchTabPicker = false
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                label,
                                color = if (selected) tokens.accent else tokens.textPrimary,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.weight(1f),
                            )
                            if (selected) Icon(Icons.Rounded.Check, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showLaunchTabPicker = false }) { Text("Close", color = tokens.accent) }
            },
        )
    }

    if (showGoogleSignIn) {
        GoogleSignInDialog(
            onCaptured = { cookie ->
                graph.changeAccount(cookie)
                showGoogleSignIn = false
                Toast.makeText(context, "Signed in with Google", Toast.LENGTH_SHORT).show()
            },
            onDismiss = { showGoogleSignIn = false },
        )
    }

    if (showJamJoinDialog) {
        var code by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { showJamJoinDialog = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            title = { Text("Join a Lounge") },
            text = {
                OutlinedTextField(
                    value = code,
                    onValueChange = { code = it.uppercase().take(8) },
                    label = { Text("Lounge code") },
                    colors = fieldColors,
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val clean = code.trim()
                    if (clean.length >= 4) {
                        showJamJoinDialog = false
                        jam.join(clean)
                    }
                }) { Text("Join", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { showJamJoinDialog = false }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }

    if (showLbDialog) {
        var tok by remember { mutableStateOf(graph.prefs.listenBrainzToken.orEmpty()) }
        AlertDialog(
            onDismissRequest = { showLbDialog = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            textContentColor = tokens.textSecondary,
            title = { Text("ListenBrainz Token") },
            text = {
                OutlinedTextField(
                    value = tok,
                    onValueChange = { tok = it },
                    label = { Text("User Token") },
                    colors = fieldColors,
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch {
                        val res = graph.scrobbleManager.validateListenBrainzToken(tok.trim())
                        Toast.makeText(context, res.fold({ "Connected: $it" }, { it.message ?: "Invalid token" }), Toast.LENGTH_SHORT).show()
                    }
                    showLbDialog = false
                }) { Text("Save", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { showLbDialog = false }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }

    if (showDiscordDialog) {
        var token by remember { mutableStateOf(graph.prefs.discordToken.orEmpty()) }
        AlertDialog(
            onDismissRequest = { showDiscordDialog = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            textContentColor = tokens.textSecondary,
            title = { Text("Discord Rich Presence") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Connects via Discord Gateway to show your listening status.", fontSize = 12.sp)
                    OutlinedTextField(
                        value = token,
                        onValueChange = { token = it },
                        label = { Text("Discord Token") },
                        colors = fieldColors,
                        singleLine = true,
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val clean = token.trim()
                    graph.prefs.discordToken = clean
                    scope.launch { graph.prefs.setDiscordEnabled(clean.isNotEmpty()) }
                    if (clean.isNotEmpty()) graph.discordClient.connect(clean) else graph.discordClient.disconnect()
                    showDiscordDialog = false
                }) { Text("Save", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { showDiscordDialog = false }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LyricsStyleRow(current: LyricsStyle, choose: (LyricsStyle) -> Unit) {
    val tokens = LocalMooziacTokens.current
    var visible by rememberSaveable { mutableStateOf(false) }
    SettingsRow(Icons.Rounded.Lyrics, "Lyrics style", current.title, { visible = true }) { SettingsChevron() }
    if (!visible) return
    ModalBottomSheet(
        onDismissRequest = { visible = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
    ) {
        LazyColumn(contentPadding = PaddingValues(start = 14.dp, end = 14.dp, bottom = 24.dp)) {
            item {
                Text("Lyrics style", Modifier.padding(horizontal = 10.dp), color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                val typography = current.lyricTypography()
                Column(Modifier.fillMaxWidth().padding(vertical = 12.dp)
                    .background(tokens.fieldFill, RoundedCornerShape(18.dp)).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(typography.spacing / 2)) {
                    Text("Under the streetlights", Modifier.fillMaxWidth(),
                        fontFamily = typography.family, fontWeight = typography.weight,
                        fontSize = typography.activeSize, lineHeight = typography.activeSize * 1.25f,
                        textAlign = typography.align, color = tokens.textPrimary)
                    Text("We walk the long way home", Modifier.fillMaxWidth(),
                        fontFamily = typography.family, fontWeight = typography.weight,
                        fontSize = typography.otherSize, lineHeight = typography.otherSize * 1.25f,
                        textAlign = typography.align, color = tokens.textPrimary.copy(typography.dim))
                }
            }
            items(LyricsStyle.entries, key = { it.id }) { style ->
                SettingsChoice(style.title, current == style, onClick = { choose(style) })
            }
            item {
                TextButton({ visible = false }, modifier = Modifier.fillMaxWidth()) {
                    Text("Done", color = tokens.accent)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ButtonAnimationRow(current: ButtonAnimation, choose: (ButtonAnimation) -> Unit) {
    val tokens = LocalMooziacTokens.current
    var visible by rememberSaveable { mutableStateOf(false) }
    SettingsRow(Icons.Rounded.PlayCircle, "Button animation", current.title, { visible = true }) {
        SettingsChevron()
    }
    if (!visible) return
    ModalBottomSheet(
        onDismissRequest = { visible = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
    ) {
        var playing by remember { mutableStateOf(false) }
        LazyColumn(contentPadding = PaddingValues(start = 14.dp, end = 14.dp, bottom = 24.dp)) {
            item {
                Text("Button animation", Modifier.padding(horizontal = 10.dp), color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text(
                    if (LocalLowPower.current) "Animations are paused in Low Power Mode."
                    else "Try the buttons here without changing playback.",
                    Modifier.padding(10.dp), color = tokens.textSecondary, fontSize = 13.sp,
                )
                Row(Modifier.fillMaxWidth().padding(bottom = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically) {
                    SkipTrackButton(false, tokens.textPrimary, {})
                    PlayPauseButton(playing, tokens.accent, { playing = !playing }, iconSize = 32.dp)
                    SkipTrackButton(true, tokens.textPrimary, {})
                }
            }
            items(ButtonAnimation.entries, key = { it.id }) { animation ->
                SettingsChoice(animation.title, current == animation, onClick = { choose(animation) })
            }
            item {
                TextButton({ visible = false }, modifier = Modifier.fillMaxWidth()) {
                    Text("Done", color = tokens.accent)
                }
            }
        }
    }
}

private enum class ProgressPicker { STYLE, VISIBILITY }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ProgressPickerSheet(
    picker: ProgressPicker,
    theme: ThemeSettings,
    meshColors: List<Color>,
    onStyle: (ProgressBarStyle) -> Unit,
    onVisibility: (ProgressBarVisibility) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val colors = remember(theme, meshColors) {
        nowPlayingThemeStyle(theme.nowPlayingTheme, meshColors, theme.pureOledBlack)
    }
    val styles = picker == ProgressPicker.STYLE
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        Text(
            if (styles) "Progress Bar Style" else "Progress Bar Visibility",
            modifier = Modifier.padding(start = 20.dp, bottom = 12.dp),
            fontFamily = AppDisplayFontFamily, fontWeight = FontWeight.Bold,
            color = tokens.textPrimary, fontSize = 23.sp,
        )
        LazyColumn(contentPadding = PaddingValues(start = 14.dp, end = 14.dp, bottom = 24.dp)) {
            if (styles) {
                items(ProgressBarStyle.entries, key = { it.id }) { style ->
                    SettingsChoice(style.title, style == theme.progressStyle, onClick = {
                        onStyle(style)
                        onDismiss()
                    }) {
                        Box(
                            modifier = Modifier.width(116.dp).height(44.dp)
                                .background(colors.bgMid, RoundedCornerShape(12.dp)),
                            contentAlignment = Alignment.Center,
                        ) {
                            ProgressTrack(
                                style = style, fraction = 0.58f, ink = colors.textPrimary,
                                primary = colors.primaryAccent, secondary = colors.secondaryAccent,
                                modifier = Modifier.fillMaxSize().padding(6.dp),
                                playing = true,
                            )
                        }
                    }
                }
            } else {
                items(ProgressBarVisibility.entries, key = { it.id }) { visibility ->
                    SettingsChoice(visibility.title, visibility == theme.progressVisibility, onClick = {
                        onVisibility(visibility)
                        onDismiss()
                    })
                }
            }
        }
    }
}

@Composable
private fun SettingsChoice(
    title: String,
    selected: Boolean,
    onClick: () -> Unit,
    preview: @Composable () -> Unit = {},
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    Row(
        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
            .background(if (selected) tokens.accent.copy(0.10f) else Color.Transparent)
            .selectable(selected, role = Role.RadioButton, onClick = { haptics.tab(); onClick() })
            .heightIn(min = 52.dp).padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        preview()
        Text(title, color = tokens.textPrimary, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
        if (selected) Icon(Icons.Rounded.Check, "Selected", tint = tokens.accent, modifier = Modifier.size(20.dp))
    }
}

private val SettingsDestructive = Color(0xFFFF453A)

/** Apple Music-style grouped section: a quiet heading and hairline-separated rows. */
@Composable
internal fun SettingsSection(
    title: String,
    content: @Composable ColumnScope.() -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    Column(modifier = Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            text = title.uppercase(),
            color = tokens.textTertiary,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 0.6.sp,
            modifier = Modifier.padding(start = 14.dp),
        )
        Column(
            modifier = Modifier
                .fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(tokens.glassFill),
            content = content,
        )
    }
}

/** Compact single-color row: monochrome accent icon, title (+ optional one-line subtitle), trailing control. */
@Composable
internal fun SettingsRow(
    icon: ImageVector,
    title: String,
    subtitle: String? = null,
    onClick: (() -> Unit)? = null,
    trailing: @Composable () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val base = Modifier
        .fillMaxWidth()
        .heightIn(min = 50.dp)
    val mod = (if (onClick != null) base.clickable { haptics.click(); onClick() } else base)
        .padding(horizontal = 14.dp, vertical = 3.dp)
    Row(
        modifier = mod,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, contentDescription = null, tint = tokens.textSecondary, modifier = Modifier.size(21.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (!subtitle.isNullOrBlank()) {
                Text(subtitle, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
        }
        trailing()
    }
}

@Composable
internal fun SettingsChevron() {
    val tokens = LocalMooziacTokens.current
    Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = tokens.textTertiary, modifier = Modifier.size(20.dp))
}

@Composable
private fun SettingsValueChevron(value: String) {
    val tokens = LocalMooziacTokens.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(
            value,
            color = tokens.textSecondary,
            fontSize = 14.sp,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 120.dp),
        )
        SettingsChevron()
    }
}

/** Plain text button, like iOS list actions (replaces the heavy outlined/filled buttons). */
@Composable
private fun SettingsTextAction(text: String, color: Color, onClick: () -> Unit) {
    val haptics = rememberMooziacHaptics()
    Text(
        text = text,
        color = color,
        fontSize = 14.sp,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable { haptics.click(); onClick() }
            .padding(horizontal = 6.dp, vertical = 6.dp),
    )
}

@Composable
internal fun SettingsDivider() {
    val tokens = LocalMooziacTokens.current
    HorizontalDivider(
        color = tokens.divider.copy(alpha = 0.62f),
        thickness = 0.5.dp,
        modifier = Modifier.padding(start = 50.dp),
    )
}

private val SettingsPage.icon: ImageVector
    get() = when (this) {
        SettingsPage.ACCOUNT -> Icons.Rounded.AccountCircle
        SettingsPage.AUDIO -> Icons.Rounded.Headphones
        SettingsPage.APPEARANCE -> Icons.Rounded.Brush
        SettingsPage.SPACES -> Icons.Rounded.Tune
        SettingsPage.STORAGE -> Icons.Rounded.Download
        SettingsPage.PERFORMANCE -> Icons.Rounded.BatterySaver
        SettingsPage.PRIVACY -> Icons.Rounded.Visibility
        SettingsPage.CONTROLS -> Icons.Rounded.Tune
        SettingsPage.SOCIAL -> Icons.Rounded.Group
        SettingsPage.UPDATES -> Icons.Rounded.SystemUpdate
    }

@Composable
private fun SettingsIndex(query: String, open: (SettingsPage) -> Unit) {
    val tokens = LocalMooziacTokens.current
    val matches = remember(query) { matchingPages(query) }
    if (matches.isEmpty()) {
        Text("No matching settings", color = tokens.textSecondary, modifier = Modifier.padding(16.dp))
        return
    }
    Column(Modifier.clip(RoundedCornerShape(18.dp)).background(tokens.glassFill)) {
        matches.forEachIndexed { index, (page, detail) ->
            if (index > 0) SettingsDivider()
            SettingsRow(page.icon, page.title, detail, onClick = { open(page) }) { SettingsChevron() }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun <T> ChoiceRow(
    title: String, icon: ImageVector, value: T, choices: List<T>,
    label: (T) -> String, hint: String? = null, choose: (T) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    var visible by rememberSaveable { mutableStateOf(false) }
    SettingsRow(icon, title, onClick = { visible = true }) { SettingsValueChevron(label(value)) }
    if (visible) {
        ModalBottomSheet(
            onDismissRequest = { visible = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = tokens.dialogSurface,
            shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        ) {
            LazyColumn(contentPadding = PaddingValues(start = 14.dp, end = 14.dp, bottom = 24.dp)) {
                item {
                    Text(title, Modifier.padding(10.dp), color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    if (hint != null) Text(hint, Modifier.padding(10.dp), color = tokens.textSecondary, fontSize = 13.sp)
                }
                items(choices) { option ->
                    SettingsChoice(label(option), option == value, onClick = {
                        choose(option)
                        visible = false
                    })
                }
            }
        }
    }
}

@Composable
private fun StreamingSettings(graph: AppGraph) {
    val options by graph.media.options.collectAsState()
    val playing by graph.media.playingFormat.collectAsState()
    val colors = mooziacSwitchColors(LocalMooziacTokens.current)
    val hint = "Applies to the next song. Automatic adjusts to your network. Actual bitrate depends on the source (typically 128–256 kbps Opus/AAC on YouTube Music)."
    SettingsSection("Streaming quality") {
        ChoiceRow("Wi-Fi quality", Icons.Rounded.Wifi, options.wifi, AudioQuality.entries, { it.label }, hint) {
            graph.media.update { copy(wifi = it) }
        }
        SettingsDivider()
        ChoiceRow("Mobile quality", Icons.Rounded.GraphicEq, options.mobile, AudioQuality.entries, { it.label }, hint) {
            graph.media.update { copy(mobile = it) }
        }
        SettingsDivider()
        ChoiceRow("Home video quality", Icons.Rounded.Videocam, options.homeVideo,
            HomeVideoQuality.entries, { it.label },
            "Off disables Home video previews. Auto chooses 240p to 480p for your connection and lowers quality if playback stalls. " +
                "Data Saver targets 240p and Low Power Mode limits video to 360p.") {
            graph.media.update { copy(homeVideo = it, homeAutoplay = it != HomeVideoQuality.OFF) }
        }
        SettingsDivider()
        SettingsRow(Icons.Rounded.MusicNote, "Current audio", playing ?: "Play a track to see real bitrate & codec") {}
    }
}

@Composable
private fun DownloadSettings(graph: AppGraph) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val options by graph.media.options.collectAsState()
    val colors = mooziacSwitchColors(LocalMooziacTokens.current)
    val tick by graph.ytDlp.completedRefreshTick.collectAsState()
    var usage by remember { mutableStateOf<DownloadUsage?>(null) }
    var loadingUsage by remember { mutableStateOf(true) }
    var bytes by remember { mutableStateOf<Long?>(null) }
    var clearing by remember { mutableStateOf(false) }
    fun size(value: Long) = android.text.format.Formatter.formatFileSize(context, value)
    LaunchedEffect(tick) {
        graph.localLibrary.changes.collectLatest {
            kotlinx.coroutines.delay(150)
            usage = withContext(Dispatchers.IO) { downloadUsage(context) }
            loadingUsage = false
        }
    }
    LaunchedEffect(options.cacheMiB, clearing) {
        if (!clearing) bytes = withContext(Dispatchers.IO) { graph.streamCache.size() }
    }
    SettingsSection("Downloads") {
        ChoiceRow("Audio quality", Icons.Rounded.GraphicEq, options.download,
            AudioQuality.entries.filter { it != AudioQuality.LOSSLESS }, { it.label },
            "Selects the source quality for new audio downloads. Available rates depend on the source.") {
            graph.media.update { copy(download = it) }
        }
        SettingsDivider()
        ChoiceRow("Default format", Icons.Rounded.MusicNote, options.format,
            DownloadFormat.entries.filterNot { it.isVideo }, { it.label },
            "Original keeps the source audio without converting it. The file type depends on the source.") {
            graph.media.update { copy(format = it) }
        }
        SettingsDivider()
        SettingsRow(Icons.Rounded.Wifi, "Wi-Fi only") {
            Switch(options.wifiDownloads, { graph.media.update { copy(wifiDownloads = it) } }, colors = colors)
        }
    }
    SettingsSection("Storage") {
        SettingsRow(Icons.Rounded.Download, "Saved downloads",
            if (loadingUsage) "Calculating…" else usage?.let { "${it.files} files · ${size(it.bytes)}" } ?: "Size unavailable") {}
        SettingsDivider()
        ChoiceRow("Cache limit", Icons.Rounded.Tune, options.cacheMiB, listOf(128, 256, 512, 1024, 2048),
            { if (it >= 1024) "${it / 1024} GiB" else "$it MiB" }) { limit ->
            scope.launch(Dispatchers.IO) { graph.streamCache.setLimit(limit) }
        }
        SettingsDivider()
        SettingsRow(Icons.Rounded.DeleteOutline, "Stream cache", bytes?.let { size(it) }) {
            if (clearing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            else if ((bytes ?: 0) > 0) SettingsTextAction("Clear", SettingsDestructive) {
                clearing = true
                scope.launch {
                    val success = withContext(Dispatchers.IO) { runCatching { graph.streamCache.clear() }.isSuccess }
                    clearing = false
                    Toast.makeText(context, if (success) "Stream cache cleared" else "Couldn’t clear cache", Toast.LENGTH_SHORT).show()
                }
            }
        }
    }
}
