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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.draw.alpha
import coil3.compose.AsyncImage
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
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
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Update
import androidx.compose.material.icons.rounded.VolumeDown
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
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
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.res.stringResource
import app.mooziac.R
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
import app.mooziac.core.data.CdStyle
import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.ui.theme.CdStylePicker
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

@OptIn(ExperimentalMaterial3Api::class)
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
    LaunchedEffect(initialPage) {
        if (initialPage != null) page = initialPage
    }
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
    var showAppIconPicker by remember { mutableStateOf(false) }
    var showAppThemePicker by remember { mutableStateOf(false) }
    var showThemePicker by remember { mutableStateOf(false) }
    var showCdStylePicker by remember { mutableStateOf(false) }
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

    Crossfade(page, animationSpec = tween(175), label = "Settings") { section ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().statusBarsPadding().imePadding().padding(horizontal = 16.dp),
            contentPadding = PaddingValues(top = 6.dp, bottom = bottomInsetPadding + 12.dp),
        ) {
            item {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = back) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), tint = tokens.textPrimary)
                    }
                    Text(
                        section?.let { stringResource(it.titleRes) } ?: stringResource(R.string.nav_settings), modifier = Modifier.weight(1f),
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
                                    text = stringResource(R.string.search_settings_hint),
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
                                contentDescription = stringResource(R.string.clear_search),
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
                SettingsSection(title = stringResource(R.string.sec_account)) {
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
                                    text = stringResource(R.string.signed_in),
                                    color = tokens.textSecondary,
                                    fontSize = 12.5.sp,
                                )
                            }
                            SettingsTextAction(stringResource(R.string.sign_out), SettingsDestructive) {
                                graph.changeAccount(null)
                                CookieManager.getInstance().removeAllCookies(null)
                            }
                        }
                    } else {
                        SettingsRow(
                            icon = Icons.Rounded.AccountCircle,
                            title = "Google / YouTube Music",
                            subtitle = if (isGoogleSignedIn) (sync.accountName?.takeIf { it.isNotBlank() } ?: stringResource(R.string.signed_in)) else if (sync.auto) "Sign in to sync your library and recent history" else "Plays without login",
                            trailing = {
                                if (!isGoogleSignedIn) {
                                    SettingsTextAction(stringResource(R.string.sign_in), tokens.accent) { showGoogleSignIn = true }
                                } else {
                                    SettingsTextAction(stringResource(R.string.sign_out), SettingsDestructive) {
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
                    "LAST" -> stringResource(R.string.row_last_opened)
                    "HOME" -> stringResource(R.string.nav_home)
                    "SEARCH" -> stringResource(R.string.nav_search)
                    "LIBRARY" -> stringResource(R.string.nav_library)
                    else -> stringResource(R.string.nav_for_you)
                }
                SettingsSection(title = stringResource(R.string.settings_page_privacy)) {
                    SettingsRow(
                        icon = Icons.Rounded.PlayCircle,
                        title = stringResource(R.string.row_default_launch_tab),
                        subtitle = tabLabel,
                        onClick = { showLaunchTabPicker = true },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Visibility,
                        title = stringResource(R.string.row_private_session),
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
                        title = stringResource(R.string.row_explicit_filter),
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
                SettingsSection(title = stringResource(R.string.sec_youtube_sync)) {
                    SettingsRow(
                        icon = Icons.Rounded.Update, title = stringResource(R.string.row_auto_sync),
                        subtitle = if (lowPower && sync.auto) "Paused in Low Power Mode"
                            else "Import account data every 6 hours. Local playlists stay private.",
                    ) {
                        Switch(checked = sync.auto, onCheckedChange = { graph.accountSync.configure(auto = it) }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.Wifi, title = stringResource(R.string.row_wifi_only)) {
                        Switch(checked = sync.wifi, onCheckedChange = { graph.accountSync.configure(wifi = it) }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.Tune, title = stringResource(R.string.row_what_to_sync),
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
                    SettingsRow(icon = Icons.Rounded.SystemUpdate, title = stringResource(R.string.row_sync_status),
                        subtitle = if (sync.groups.isEmpty()) "Select a category" else listOf(sync.message, last)
                            .filter { it.isNotBlank() }.joinToString(" · ")) {
                        if (!sync.running && !sync.queued && sync.groups.isNotEmpty()) {
                            SettingsTextAction(stringResource(R.string.sync_now), tokens.accent) { graph.accountSync.syncNow() }
                        }
                    }
                }
            }

            if (section == SettingsPage.SPACES) item { SpacesSettings(graph) }
            if (section == SettingsPage.PERFORMANCE) item {
                val mediaOptions by graph.media.options.collectAsState()
                val pm = context.getSystemService(android.os.PowerManager::class.java)
                val unrestricted = pm?.isIgnoringBatteryOptimizations(context.packageName) == true
                SettingsSection(title = stringResource(R.string.sec_performance)) {
                    SettingsRow(icon = Icons.Rounded.BatterySaver, title = stringResource(R.string.row_low_power),
                        subtitle = "Reduces motion and polling, pauses previews and auto-sync") {
                        Switch(checked = lowPower, onCheckedChange = graph.accountSync::setLowPower, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(icon = Icons.Rounded.BatterySaver, title = stringResource(R.string.row_data_saver),
                        subtitle = "Reduces audio and Home video data use") {
                        Switch(checked = mediaOptions.dataSaver, onCheckedChange = { graph.media.update { copy(dataSaver = it) } }, colors = switchColors)
                    }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.BatterySaver,
                        title = stringResource(R.string.row_battery_opt),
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
                        title = stringResource(R.string.row_keep_screen_on),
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
                SettingsSection(title = stringResource(R.string.sec_theme_display)) {
                    SettingsRow(
                        icon = Icons.Rounded.Palette,
                        title = stringResource(R.string.row_app_theme),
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
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Apps,
                        title = "App Icon",
                        subtitle = theme.appIconStyle.title,
                        onClick = { showAppIconPicker = true },
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AppIconPreviewSwatch(
                                    style = theme.appIconStyle,
                                    modifier = Modifier.size(26.dp),
                                )
                                SettingsChevron()
                            }
                        },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Brush,
                        title = stringResource(R.string.row_player_themes),
                        subtitle = if (theme.nowPlayingTheme == NowPlayingTheme.CD) "CD · ${theme.cdStyle.title}" else theme.nowPlayingTheme.title,
                        onClick = { showThemePicker = true },
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                ThemePreviewSwatch(
                                    theme = theme.nowPlayingTheme,
                                    cdStyle = theme.cdStyle,
                                    modifier = Modifier.size(24.dp),
                                )
                                SettingsChevron()
                            }
                        },
                    )
                    if (theme.nowPlayingTheme == NowPlayingTheme.CD) {
                        SettingsDivider()
                        SettingsRow(
                            icon = Icons.Rounded.GraphicEq,
                            title = "CD Style",
                            subtitle = theme.cdStyle.title,
                            onClick = { showCdStylePicker = true },
                            trailing = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    ThemePreviewSwatch(
                                        theme = NowPlayingTheme.CD,
                                        cdStyle = theme.cdStyle,
                                        modifier = Modifier.size(24.dp),
                                    )
                                    SettingsChevron()
                                }
                            },
                        )
                    }
                    SettingsDivider()
                    SettingsRow(Icons.Rounded.TextFields, stringResource(R.string.row_app_font), theme.appFont.title,
                        onClick = { showFontPicker = true }, trailing = { SettingsChevron() })
                }
                SettingsSection(title = stringResource(R.string.sec_now_playing)) {
                    val progressLocked = theme.nowPlayingTheme == NowPlayingTheme.APPLE_MUSIC ||
                        theme.nowPlayingTheme == NowPlayingTheme.SPOTIFY
                    SettingsRow(
                        icon = Icons.Rounded.Tune,
                        title = stringResource(R.string.row_progress_bar_style),
                        subtitle = if (progressLocked) "Fixed in ${theme.nowPlayingTheme.title} theme" else theme.progressStyle.title,
                        enabled = !progressLocked,
                        onClick = if (progressLocked) null else ({ progressPicker = ProgressPicker.STYLE }),
                        trailing = { if (!progressLocked) SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Visibility,
                        title = stringResource(R.string.row_progress_bar_visibility),
                        subtitle = if (progressLocked) "Always shown in ${theme.nowPlayingTheme.title} theme" else theme.progressVisibility.title,
                        enabled = !progressLocked,
                        onClick = if (progressLocked) null else ({ progressPicker = ProgressPicker.VISIBILITY }),
                        trailing = { if (!progressLocked) SettingsChevron() },
                    )
                    SettingsDivider()
                    LyricsStyleRow(theme.lyricsStyle) { style ->
                        scope.launch { graph.prefs.setLyricsStyle(style) }
                    }
                    SettingsDivider()
                    ButtonAnimationRow(theme.buttonAnimation) { animation ->
                        scope.launch { graph.prefs.setButtonAnimation(animation) }
                    }
                }
                SettingsSection(title = "Home Shortcut") {
                    SettingsRow(Icons.Rounded.Videocam, stringResource(R.string.row_show_youtube_icon), "Show the YouTube mode shortcut on For You") {
                        Switch(headerMedia.showHeaderYouTube, { graph.media.update { copy(showHeaderYouTube = it) } }, colors = switchColors)
                    }
                }
            }

            if (section == SettingsPage.LANGUAGE) item {
                val systemDefaultLabel = stringResource(R.string.system_default)
                val appLocales = remember(systemDefaultLabel) {
                    listOf(
                        "" to systemDefaultLabel,
                        "en" to "English",
                        "hi" to "हिन्दी (Hindi)",
                        "es" to "Español",
                        "pt" to "Português",
                        "fr" to "Français",
                        "de" to "Deutsch",
                        "ja" to "日本語",
                        "ko" to "한국어",
                        "ar" to "العربية",
                        "zh-CN" to "中文 (简体)",
                        "ru" to "Русский",
                        "id" to "Bahasa Indonesia",
                    )
                }
                val localePrefs = remember { context.getSharedPreferences("app_locale", android.content.Context.MODE_PRIVATE) }
                var selectedLocale by remember { mutableStateOf(localePrefs.getString("locale_tag", "").orEmpty()) }

                LaunchedEffect(Unit) { app.mooziac.core.lyrics.LyricsSettings.load(context) }
                var preferWordSync by remember { mutableStateOf(app.mooziac.core.lyrics.LyricsSettings.preferWordSync) }
                var disabledLyrics by remember { mutableStateOf(app.mooziac.core.lyrics.LyricsSettings.disabledProviders) }
                var lyricsLang by remember { mutableStateOf(app.mooziac.core.lyrics.LyricsSettings.lyricsLanguage) }

                SettingsSection(title = stringResource(R.string.language)) {
                    ChoiceRow(
                        title = stringResource(R.string.app_language),
                        icon = Icons.Rounded.TextFields,
                        value = appLocales.firstOrNull { it.first == selectedLocale } ?: appLocales.first(),
                        choices = appLocales,
                        label = { it.second },
                    ) { (tag, _) ->
                        selectedLocale = tag
                        localePrefs.edit().putString("locale_tag", tag).apply()
                        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                            val lm = context.getSystemService(android.app.LocaleManager::class.java)
                            lm?.applicationLocales = if (tag.isBlank()) {
                                android.os.LocaleList.getEmptyLocaleList()
                            } else {
                                android.os.LocaleList.forLanguageTags(tag)
                            }
                        } else {
                            (context as? android.app.Activity)?.recreate()
                        }
                    }
                    SettingsDivider()
                    val origLabel = stringResource(R.string.lyrics_original)
                    val lyricLangChoices = remember(origLabel) {
                        app.mooziac.core.lyrics.LyricsSettings.LYRICS_LANGUAGES.map { (tag, label) ->
                            if (tag.isBlank()) tag to origLabel else tag to label
                        }
                    }
                    ChoiceRow(
                        title = stringResource(R.string.lyrics_language),
                        icon = Icons.Rounded.Lyrics,
                        value = lyricLangChoices.firstOrNull { it.first == lyricsLang } ?: lyricLangChoices.first(),
                        choices = lyricLangChoices,
                        label = { it.second },
                    ) { (tag, _) ->
                        lyricsLang = tag
                        app.mooziac.core.lyrics.LyricsSettings.setLyricsLanguage(context, tag)
                        graph.player.reloadCurrentLyrics()
                    }
                }

                SettingsSection(stringResource(R.string.lyrics_section)) {
                    var lyricsPrefs = remember { context.getSharedPreferences("mooziac_lyrics_prefs", android.content.Context.MODE_PRIVATE) }
                    var romanizeLyrics by remember { mutableStateOf(lyricsPrefs.getBoolean("romanize_lyrics", false)) }
                    SettingsRow(
                        icon = Icons.Rounded.TextFields,
                        title = "Romanize non-Latin lyrics",
                        subtitle = "Offline transliteration for Hindi, Japanese, Korean & Cyrillic",
                    ) {
                        Switch(
                            checked = romanizeLyrics,
                            onCheckedChange = {
                                romanizeLyrics = it
                                lyricsPrefs.edit().putBoolean("romanize_lyrics", it).apply()
                            },
                            colors = switchColors,
                        )
                    }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Lyrics,
                        title = stringResource(R.string.prefer_word_sync),
                        subtitle = stringResource(R.string.prefer_word_sync_sub),
                    ) {
                        Switch(
                            checked = preferWordSync,
                            onCheckedChange = {
                                preferWordSync = it
                                app.mooziac.core.lyrics.LyricsSettings.setPreferWordSync(context, it)
                            },
                            colors = switchColors,
                        )
                    }
                }
                SettingsSection("Lyrics Providers") {
                    app.mooziac.core.lyrics.LyricsSettings.ALL_PROVIDERS.forEachIndexed { idx, provider ->
                        if (idx > 0) SettingsDivider()
                        val isOn = provider !in disabledLyrics
                        SettingsRow(
                            icon = Icons.Rounded.MusicNote,
                            title = provider,
                            subtitle = when (provider) {
                                "BetterLyrics" -> "TTML word-by-word synced lyrics"
                                "LyricsPlus" -> "Multi-source synced lyrics"
                                "SimpMusic" -> "Community synced lyrics"
                                "LRCLIB" -> "Open synced lyrics database"
                                "KuGou" -> "Asian & global word/line synced lyrics"
                                "NetEase" -> "NetEase Cloud Music LRC fallback"
                                "YouTube" -> "Official YouTube transcript fallback"
                                "lyrics.ovh" -> "Plain text final fallback"
                                else -> null
                            },
                        ) {
                            Switch(
                                checked = isOn,
                                onCheckedChange = { on ->
                                    app.mooziac.core.lyrics.LyricsSettings.setProviderEnabled(context, provider, on)
                                    disabledLyrics = app.mooziac.core.lyrics.LyricsSettings.disabledProviders
                                },
                                colors = switchColors,
                            )
                        }
                    }
                }
            }

            if (section == SettingsPage.AUDIO) item {
                StreamingSettings(graph)
                SettingsSection(title = stringResource(R.string.sec_playback)) {
                    SettingsRow(Icons.Rounded.GraphicEq, stringResource(R.string.equalizer),
                        subtitle = "10-Band & System",
                        onClick = { showEqualizer = true }) { SettingsChevron() }
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.FastForward,
                        title = stringResource(R.string.row_sponsorblock),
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
                        title = stringResource(R.string.row_skip_silence),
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
                        title = stringResource(R.string.row_crossfade),
                        subtitle = if (playbackPrefs.crossfadeSec == 0) stringResource(R.string.off) else "${playbackPrefs.crossfadeSec}s smooth transition",
                        onClick = { showCrossfadePicker = true },
                        trailing = { SettingsChevron() },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.PlayCircle,
                        title = stringResource(R.string.row_autoplay_similar),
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
                        title = stringResource(R.string.row_gapless),
                        subtitle = if (playbackPrefs.crossfadeSec > 0) "Paused while crossfade is active" else "Eliminate silence between consecutive tracks",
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
                        title = stringResource(R.string.row_volume_norm),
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
                    val autoEqPrefs = remember { context.getSharedPreferences("mooziac_audio_prefs", android.content.Context.MODE_PRIVATE) }
                    var autoEqId by remember { mutableStateOf(autoEqPrefs.getString("autoeq_preset", "flat") ?: "flat") }
                    val currentAutoEq = app.mooziac.core.playback.AutoEqPreset.builtIn.firstOrNull { it.id == autoEqId }
                        ?: app.mooziac.core.playback.AutoEqPreset.builtIn.first()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = "AutoEQ Headphone Preset",
                        subtitle = currentAutoEq.name,
                        onClick = {
                            val presets = app.mooziac.core.playback.AutoEqPreset.builtIn
                            val next = presets[(presets.indexOfFirst { it.id == autoEqId } + 1) % presets.size]
                            autoEqId = next.id
                            autoEqPrefs.edit().putString("autoeq_preset", next.id).apply()
                            app.mooziac.core.playback.EqSettings.load(context)
                            app.mooziac.core.playback.EqSettings.enabled = next.id != "flat"
                            for (i in 0 until minOf(app.mooziac.core.playback.EqSettings.BANDS, next.gainsDb10Band.size)) {
                                app.mooziac.core.playback.EqSettings.gains[i] = next.gainsDb10Band[i]
                            }
                            app.mooziac.core.playback.EqSettings.save(context)
                            Toast.makeText(context, "AutoEQ applied: ${next.name}", Toast.LENGTH_SHORT).show()
                        },
                        trailing = { SettingsValueChevron("Cycle") },
                    )
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = stringResource(R.string.row_bg_playback),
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
                SettingsSection(title = stringResource(R.string.sec_controls_touch)) {
                    MooziTouchSettingsRow()
                    SettingsDivider()
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = stringResource(R.string.row_pause_disconnect),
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
                        title = stringResource(R.string.row_resume_bt),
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
                        title = stringResource(R.string.row_offline_mode),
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

            if (section == SettingsPage.CONTROLS) item {
                SettingsSection(stringResource(R.string.remote_control)) {
                    val connectState by app.mooziac.core.connect.MooziacConnectClient.state.collectAsState()
                    val discovered by app.mooziac.core.connect.MooziacConnectClient.discovered.collectAsState()
                    val savedDevices by app.mooziac.core.connect.MooziacConnectClient.savedDevices.collectAsState()
                    var showConnectDialog by remember { mutableStateOf(false) }

                    LaunchedEffect(Unit) {
                        app.mooziac.core.connect.MooziacConnectClient.loadSavedDevices(context)
                    }

                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = stringResource(R.string.control_mac_windows),
                        subtitle = if (connectState.connected) {
                            "Connected · ${connectState.deviceName} (${connectState.os})"
                        } else if (discovered.isNotEmpty()) {
                            "${discovered.size} desktop(s) nearby on Wi-Fi"
                        } else if (savedDevices.isNotEmpty()) {
                            "${savedDevices.size} saved device(s)"
                        } else {
                            stringResource(R.string.pair_desktop_hint)
                        },
                        onClick = { showConnectDialog = true },
                    ) { SettingsChevron() }

                    if (showConnectDialog) {
                        LaunchedEffect(Unit) {
                            app.mooziac.core.connect.MooziacConnectClient.loadSavedDevices(context)
                            app.mooziac.core.connect.MooziacConnectClient.startDiscovery()
                        }
                        DisposableEffect(Unit) {
                            onDispose { app.mooziac.core.connect.MooziacConnectClient.stopDiscovery() }
                        }
                        val (savedHost, savedPort) = remember { app.mooziac.core.connect.MooziacConnectClient.lastHost(context) }
                        var hostInput by remember { mutableStateOf(savedHost) }
                        var pinInput by remember { mutableStateOf("") }
                        var dragSeekMs by remember { mutableStateOf<Float?>(null) }
                        var dragVolume by remember { mutableStateOf<Float?>(null) }
                        var preMuteVolume by remember { mutableStateOf(0.5f) }
                        val playerSt by graph.player.displayState.collectAsState()
                        val haptics = rememberMooziacHaptics()

                        ModalBottomSheet(
                            onDismissRequest = { showConnectDialog = false },
                            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                            containerColor = tokens.dialogSurface,
                            shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .verticalScroll(rememberScrollState())
                                    .padding(horizontal = 22.dp)
                                    .padding(bottom = 28.dp),
                                verticalArrangement = Arrangement.spacedBy(16.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                if (connectState.connected) {
                                    val isCurrentSaved = savedDevices.any { it.host == connectState.host && it.port == connectState.port }
                                    // Live connection badge + Save button
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Row(
                                            modifier = Modifier
                                                .weight(1f, fill = false)
                                                .clip(CircleShape)
                                                .background(Color(0xFF35C87A).copy(alpha = 0.14f))
                                                .padding(horizontal = 12.dp, vertical = 6.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                                        ) {
                                            Box(
                                                Modifier
                                                    .size(7.dp)
                                                    .clip(CircleShape)
                                                    .background(Color(0xFF35C87A)),
                                            )
                                            Text(
                                                text = "${connectState.deviceName} · ${connectState.os}",
                                                color = tokens.textPrimary,
                                                fontSize = 12.5.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                        Spacer(Modifier.width(8.dp))
                                        Row(
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(tokens.glassFill)
                                                .clickable {
                                                    haptics.click()
                                                    if (isCurrentSaved) {
                                                        app.mooziac.core.connect.MooziacConnectClient.removeSavedDevice(
                                                            context,
                                                            connectState.host,
                                                            connectState.port,
                                                        )
                                                    } else if (connectState.host.isNotBlank()) {
                                                        app.mooziac.core.connect.MooziacConnectClient.saveDevice(
                                                            context,
                                                            app.mooziac.core.connect.SavedConnectDevice(
                                                                host = connectState.host,
                                                                port = connectState.port,
                                                                name = connectState.deviceName.ifBlank { connectState.host },
                                                                os = connectState.os.ifBlank { "Desktop" },
                                                                pin = app.mooziac.core.connect.MooziacConnectClient.activePin,
                                                            ),
                                                        )
                                                    }
                                                }
                                                .padding(horizontal = 11.dp, vertical = 6.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                                        ) {
                                            Icon(
                                                imageVector = if (isCurrentSaved) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                                                contentDescription = if (isCurrentSaved) "Saved" else "Save device",
                                                tint = if (isCurrentSaved) tokens.accent else tokens.textSecondary,
                                                modifier = Modifier.size(16.dp),
                                            )
                                            Text(
                                                text = if (isCurrentSaved) "Saved" else "Save",
                                                color = if (isCurrentSaved) tokens.accent else tokens.textPrimary,
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.SemiBold,
                                            )
                                        }
                                    }

                                    // Desktop Now Playing artwork
                                    Box(
                                        modifier = Modifier
                                            .size(164.dp)
                                            .clip(RoundedCornerShape(22.dp))
                                            .background(tokens.glassStrongFill),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (connectState.artworkUrl.isNotBlank()) {
                                            AsyncImage(
                                                model = connectState.artworkUrl,
                                                contentDescription = connectState.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        } else {
                                            Icon(
                                                imageVector = Icons.Rounded.MusicNote,
                                                contentDescription = null,
                                                tint = tokens.textSecondary,
                                                modifier = Modifier.size(56.dp),
                                            )
                                        }
                                    }

                                    // Track info
                                    Column(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(3.dp),
                                    ) {
                                        Text(
                                            text = connectState.title.ifBlank { "Nothing playing" },
                                            color = tokens.textPrimary,
                                            fontFamily = AppDisplayFontFamily,
                                            fontSize = 19.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = connectState.artist.ifBlank { "Desktop ready for playback" },
                                            color = tokens.textSecondary,
                                            fontSize = 13.5.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }

                                    // Seek slider + timestamps
                                    val duration = connectState.durationMs.coerceAtLeast(1L)
                                    val shownMs = (dragSeekMs?.toLong() ?: connectState.positionMs).coerceIn(0L, duration)
                                    fun fmt(ms: Long): String {
                                        val total = (ms / 1000L).coerceAtLeast(0L)
                                        return "%d:%02d".format(total / 60L, total % 60L)
                                    }
                                    Column(Modifier.fillMaxWidth()) {
                                        Slider(
                                            value = shownMs.toFloat(),
                                            onValueChange = { dragSeekMs = it },
                                            onValueChangeFinished = {
                                                dragSeekMs?.let { ms ->
                                                    app.mooziac.core.connect.MooziacConnectClient.sendCommand(
                                                        action = "seek",
                                                        value = (ms / 1000.0),
                                                    )
                                                }
                                                dragSeekMs = null
                                            },
                                            valueRange = 0f..duration.toFloat(),
                                            enabled = connectState.durationMs > 0L,
                                            colors = SliderDefaults.colors(
                                                thumbColor = tokens.accent,
                                                activeTrackColor = tokens.accent,
                                                inactiveTrackColor = tokens.glassStrongFill,
                                            ),
                                        )
                                        Row(
                                            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(fmt(shownMs), color = tokens.textSecondary, fontSize = 11.5.sp)
                                            Text(fmt(connectState.durationMs), color = tokens.textSecondary, fontSize = 11.5.sp)
                                        }
                                    }

                                    // Tactile circular transport controls
                                    Row(
                                        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                                        horizontalArrangement = Arrangement.SpaceEvenly,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(52.dp)
                                                .clip(CircleShape)
                                                .background(tokens.glassFill)
                                                .clickable {
                                                    haptics.click()
                                                    app.mooziac.core.connect.MooziacConnectClient.sendCommand("prev")
                                                },
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(Icons.Rounded.SkipPrevious, stringResource(R.string.previous), tint = tokens.textPrimary, modifier = Modifier.size(28.dp))
                                        }
                                        Box(
                                            modifier = Modifier
                                                .size(68.dp)
                                                .clip(CircleShape)
                                                .background(tokens.accent)
                                                .clickable {
                                                    haptics.confirm()
                                                    app.mooziac.core.connect.MooziacConnectClient.sendCommand("toggle")
                                                },
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(
                                                imageVector = if (connectState.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                                contentDescription = if (connectState.isPlaying) stringResource(R.string.pause) else stringResource(R.string.play),
                                                tint = tokens.onAccent,
                                                modifier = Modifier.size(34.dp),
                                            )
                                        }
                                        Box(
                                            modifier = Modifier
                                                .size(52.dp)
                                                .clip(CircleShape)
                                                .background(tokens.glassFill)
                                                .clickable {
                                                    haptics.click()
                                                    app.mooziac.core.connect.MooziacConnectClient.sendCommand("next")
                                                },
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(Icons.Rounded.SkipNext, stringResource(R.string.next), tint = tokens.textPrimary, modifier = Modifier.size(28.dp))
                                        }
                                    }

                                    // Volume slider
                                    val shownVolume = (dragVolume ?: connectState.volume).coerceIn(0f, 1f)
                                    val volIcon = when {
                                        shownVolume <= 0.01f -> Icons.Rounded.VolumeOff
                                        shownVolume < 0.5f -> Icons.Rounded.VolumeDown
                                        else -> Icons.Rounded.VolumeUp
                                    }
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(16.dp))
                                            .background(tokens.glassFill)
                                            .padding(horizontal = 10.dp, vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(34.dp)
                                                .clip(CircleShape)
                                                .clickable {
                                                    haptics.click()
                                                    val target = if (shownVolume > 0.01f) {
                                                        preMuteVolume = shownVolume
                                                        0f
                                                    } else {
                                                        preMuteVolume.coerceIn(0.15f, 1f)
                                                    }
                                                    dragVolume = null
                                                    app.mooziac.core.connect.MooziacConnectClient.sendCommand(
                                                        action = "volume",
                                                        value = target.toDouble(),
                                                    )
                                                },
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(
                                                imageVector = volIcon,
                                                contentDescription = "Volume",
                                                tint = tokens.textPrimary,
                                                modifier = Modifier.size(20.dp),
                                            )
                                        }
                                        Slider(
                                            value = shownVolume,
                                            onValueChange = { v ->
                                                val clamped = v.coerceIn(0f, 1f)
                                                dragVolume = clamped
                                                app.mooziac.core.connect.MooziacConnectClient.sendCommand(
                                                    action = "volume",
                                                    value = clamped.toDouble(),
                                                )
                                            },
                                            onValueChangeFinished = { dragVolume = null },
                                            valueRange = 0f..1f,
                                            modifier = Modifier.weight(1f),
                                            colors = SliderDefaults.colors(
                                                thumbColor = tokens.accent,
                                                activeTrackColor = tokens.accent,
                                                inactiveTrackColor = tokens.glassStrongFill,
                                            ),
                                        )
                                        Text(
                                            text = "${(shownVolume * 100f).toInt()}%",
                                            color = tokens.textSecondary,
                                            fontSize = 11.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier.width(34.dp),
                                        )
                                    }

                                    // Hand-off current song button
                                    playerSt.currentTrack?.takeIf { !it.isLocal }?.let { cur ->
                                        Button(
                                            onClick = {
                                                haptics.confirm()
                                                app.mooziac.core.connect.MooziacConnectClient.sendCommand(
                                                    action = "play_video",
                                                    videoId = cur.id,
                                                    title = cur.title,
                                                    artist = cur.artist,
                                                )
                                            },
                                            colors = ButtonDefaults.buttonColors(
                                                containerColor = tokens.glassFill,
                                                contentColor = tokens.textPrimary,
                                            ),
                                            shape = RoundedCornerShape(14.dp),
                                            modifier = Modifier.fillMaxWidth().height(46.dp),
                                        ) {
                                            Icon(Icons.Rounded.PlayCircle, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                                            Spacer(Modifier.width(8.dp))
                                            Text(
                                                text = "Play “${cur.title}” on ${connectState.deviceName.ifBlank { "Desktop" }}",
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                fontSize = 13.sp,
                                                fontWeight = FontWeight.SemiBold,
                                            )
                                        }
                                    }

                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        TextButton(onClick = { app.mooziac.core.connect.MooziacConnectClient.disconnect() }) {
                                            Text(stringResource(R.string.disconnect), color = SettingsDestructive, fontWeight = FontWeight.SemiBold)
                                        }
                                        TextButton(onClick = { showConnectDialog = false }) {
                                            Text(stringResource(R.string.close), color = tokens.textSecondary)
                                        }
                                    }
                                } else {
                                    Text(
                                        text = stringResource(R.string.remote_control),
                                        color = tokens.textPrimary,
                                        fontFamily = AppDisplayFontFamily,
                                        fontSize = 21.sp,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    if (savedDevices.isNotEmpty()) {
                                        Text(
                                            text = "Saved Devices",
                                            color = tokens.textSecondary,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                        savedDevices.forEach { dev ->
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clip(RoundedCornerShape(14.dp))
                                                    .background(tokens.glassFill)
                                                    .clickable {
                                                        hostInput = dev.host
                                                        pinInput = dev.pin
                                                        if (dev.pin.length == 6) {
                                                            haptics.confirm()
                                                            app.mooziac.core.connect.MooziacConnectClient.connect(context, dev.host, dev.port, dev.pin)
                                                        }
                                                    }
                                                    .padding(start = 14.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Column(Modifier.weight(1f)) {
                                                    Text(
                                                        "${dev.name} (${dev.os})",
                                                        color = tokens.textPrimary,
                                                        fontSize = 14.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                    Text(
                                                        if (dev.pin.length == 6) "${dev.host} · Tap to connect" else "${dev.host} · Enter PIN",
                                                        color = tokens.textSecondary,
                                                        fontSize = 11.5.sp,
                                                    )
                                                }
                                                Box(
                                                    modifier = Modifier
                                                        .size(34.dp)
                                                        .clip(CircleShape)
                                                        .clickable {
                                                            haptics.click()
                                                            app.mooziac.core.connect.MooziacConnectClient.removeSavedDevice(context, dev.host, dev.port)
                                                        },
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.DeleteOutline,
                                                        contentDescription = "Remove saved device",
                                                        tint = SettingsDestructive,
                                                        modifier = Modifier.size(18.dp),
                                                    )
                                                }
                                            }
                                        }
                                    }
                                    if (discovered.isNotEmpty()) {
                                        Text(
                                            text = "Nearby Desktops",
                                            color = tokens.textSecondary,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                        discovered.forEach { dev ->
                                            val isSaved = savedDevices.any { it.host == dev.host && it.port == dev.port }
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clip(RoundedCornerShape(14.dp))
                                                    .background(tokens.glassFill)
                                                    .clickable {
                                                        hostInput = dev.host
                                                        val savedMatch = savedDevices.firstOrNull { it.host == dev.host && it.port == dev.port }
                                                        if (savedMatch != null && savedMatch.pin.length == 6) {
                                                            pinInput = savedMatch.pin
                                                        }
                                                    }
                                                    .padding(start = 14.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Column(Modifier.weight(1f)) {
                                                    Text(
                                                        "${dev.name} (${dev.os})",
                                                        color = tokens.textPrimary,
                                                        fontSize = 14.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                    Text(dev.host, color = tokens.accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                                }
                                                Box(
                                                    modifier = Modifier
                                                        .size(34.dp)
                                                        .clip(CircleShape)
                                                        .clickable {
                                                            haptics.click()
                                                            if (isSaved) {
                                                                app.mooziac.core.connect.MooziacConnectClient.removeSavedDevice(context, dev.host, dev.port)
                                                            } else {
                                                                app.mooziac.core.connect.MooziacConnectClient.saveDevice(
                                                                    context,
                                                                    app.mooziac.core.connect.SavedConnectDevice(
                                                                        host = dev.host,
                                                                        port = dev.port,
                                                                        name = dev.name,
                                                                        os = dev.os,
                                                                        pin = if (hostInput == dev.host && pinInput.length == 6) pinInput else "",
                                                                    ),
                                                                )
                                                            }
                                                        },
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Icon(
                                                        if (isSaved) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                                                        contentDescription = if (isSaved) "Remove saved" else "Save device",
                                                        tint = if (isSaved) tokens.accent else tokens.textSecondary,
                                                        modifier = Modifier.size(18.dp),
                                                    )
                                                }
                                            }
                                        }
                                    }
                                    OutlinedTextField(
                                        value = hostInput,
                                        onValueChange = { hostInput = it },
                                        singleLine = true,
                                        label = { Text("Desktop IP (same Wi-Fi)") },
                                        colors = fieldColors,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    OutlinedTextField(
                                        value = pinInput,
                                        onValueChange = { pinInput = it.filter(Char::isDigit).take(6) },
                                        singleLine = true,
                                        label = { Text("6-digit PIN from Desktop") },
                                        colors = fieldColors,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    connectState.error?.let { err ->
                                        Text(err, color = SettingsDestructive, fontSize = 12.5.sp, modifier = Modifier.fillMaxWidth())
                                    }
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        OutlinedButton(
                                            onClick = { showConnectDialog = false },
                                            shape = RoundedCornerShape(14.dp),
                                            modifier = Modifier.weight(1f).height(46.dp),
                                        ) {
                                            Text(stringResource(R.string.close), color = tokens.textSecondary)
                                        }
                                        Button(
                                            enabled = hostInput.isNotBlank() && pinInput.length == 6,
                                            onClick = {
                                                app.mooziac.core.connect.MooziacConnectClient.connect(context, hostInput, savedPort, pinInput)
                                            },
                                            colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                                            shape = RoundedCornerShape(14.dp),
                                            modifier = Modifier.weight(1f).height(46.dp),
                                        ) {
                                            Text(stringResource(R.string.pair), fontWeight = FontWeight.Bold)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

            }

            if (section == SettingsPage.CONTROLS) item {
                val castState by app.mooziac.core.cast.CastDeviceClient.state.collectAsState()
                val castDevices by app.mooziac.core.cast.CastDeviceClient.devices.collectAsState()
                var showCastSheet by remember { mutableStateOf(false) }

                SettingsSection("Chromecast") {
                    SettingsRow(
                        icon = Icons.Rounded.Headphones,
                        title = "Cast to TV / Speaker",
                        subtitle = if (castState.connected) {
                            "Casting to ${castState.device?.name.orEmpty()} · ${castState.status}"
                        } else if (castDevices.isNotEmpty()) {
                            "${castDevices.size} Cast device(s) on Wi-Fi"
                        } else {
                            "Stream current song over local Wi-Fi"
                        },
                        onClick = { showCastSheet = true },
                    ) { SettingsChevron() }
                }

                if (showCastSheet) {
                    LaunchedEffect(Unit) { app.mooziac.core.cast.CastDeviceClient.startDiscovery(context) }
                    DisposableEffect(Unit) {
                        onDispose { app.mooziac.core.cast.CastDeviceClient.stopDiscovery() }
                    }
                    val playerSt by graph.player.displayState.collectAsState()
                    ModalBottomSheet(
                        onDismissRequest = { showCastSheet = false },
                        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                        containerColor = tokens.dialogSurface,
                        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
                    ) {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 22.dp).padding(bottom = 28.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text("Chromecast", color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 21.sp, fontWeight = FontWeight.Bold)
                            if (castState.connected) {
                                Text("Connected to ${castState.device?.name.orEmpty()}", color = Color(0xFF35C87A), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                Text(castState.title.ifBlank { "Idle" }, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Button(
                                        onClick = { app.mooziac.core.cast.CastDeviceClient.togglePlayPause() },
                                        colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                                        shape = RoundedCornerShape(14.dp),
                                        modifier = Modifier.weight(1f).height(44.dp),
                                    ) { Text(if (castState.isPlaying) "Pause" else "Play", fontWeight = FontWeight.Bold) }
                                    OutlinedButton(
                                        onClick = { app.mooziac.core.cast.CastDeviceClient.stopAndDisconnect() },
                                        shape = RoundedCornerShape(14.dp),
                                        modifier = Modifier.weight(1f).height(44.dp),
                                    ) { Text("Stop Cast", color = SettingsDestructive) }
                                }
                            } else {
                                if (castDevices.isEmpty()) {
                                    Text("Searching for Chromecast devices on Wi-Fi…", color = tokens.textSecondary, fontSize = 13.sp)
                                } else {
                                    castDevices.forEach { dev ->
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(14.dp))
                                                .background(tokens.glassFill)
                                                .clickable {
                                                    val cur = playerSt.currentTrack
                                                    if (cur != null) {
                                                        scope.launch(Dispatchers.IO) {
                                                            val proxied = if (cur.isLocal) {
                                                                val f = java.io.File(cur.artworkUrl.takeIf { it.startsWith("/") }.orEmpty())
                                                                if (f.exists()) app.mooziac.core.cast.CastStreamProxy.hostFile(f, "audio/mpeg") else null
                                                            } else {
                                                                val resolved = graph.streamResolver.resolve(cur.id, preferVideo = false)
                                                                resolved?.let { r ->
                                                                    app.mooziac.core.cast.CastStreamProxy.hostUrl(r.url, r.headers, r.mimeType)
                                                                }
                                                            }
                                                            if (proxied != null) {
                                                                app.mooziac.core.cast.CastDeviceClient.castMedia(
                                                                    device = dev,
                                                                    mediaUrl = proxied,
                                                                    mimeType = "audio/mp4",
                                                                    title = cur.title,
                                                                    artist = cur.artist,
                                                                    artworkUrl = cur.artworkUrl,
                                                                )
                                                            }
                                                        }
                                                    } else {
                                                        Toast.makeText(context, "Play a song first to cast", Toast.LENGTH_SHORT).show()
                                                    }
                                                }
                                                .padding(horizontal = 14.dp, vertical = 12.dp),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            Column {
                                                Text(dev.name, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                                                Text(dev.host, color = tokens.textSecondary, fontSize = 12.sp)
                                            }
                                            Text("Cast", color = tokens.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                                        }
                                    }
                                }
                                castState.error?.let { err ->
                                    Text(err, color = SettingsDestructive, fontSize = 12.5.sp)
                                }
                            }
                        }
                    }
                }
            }

            if (section == SettingsPage.SOCIAL) item {
                SettingsSection(title = stringResource(R.string.sec_listen_together)) {
                    SettingsRow(
                        icon = Icons.Rounded.Person,
                        title = stringResource(R.string.row_display_name),
                        onClick = jam.editName,
                        trailing = { SettingsValueChevron(jam.displayName.ifBlank { "Set name" }) },
                    )
                    SettingsDivider()
                    if (jamSnap.isConnected) {
                        SettingsRow(
                            icon = Icons.Rounded.Group,
                            title = "${stringResource(R.string.nav_lounge)} ${jamSnap.code}",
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
                            title = stringResource(R.string.row_start_lounge),
                            subtitle = "Mac, Windows & Android",
                            onClick = jam.create,
                            trailing = { SettingsChevron() },
                        )
                        SettingsDivider()
                        SettingsRow(
                            icon = Icons.Rounded.Forum,
                            title = stringResource(R.string.row_join_lounge),
                            onClick = { showJamJoinDialog = true },
                            trailing = { SettingsChevron() },
                        )
                    }
                }
            }

            if (section == SettingsPage.SOCIAL) item {
                SettingsSection(title = stringResource(R.string.sec_scrobbling)) {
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
                                is UpdateState.ReadyToInstall -> SettingsTextAction(stringResource(R.string.install), tokens.accent, graph.updater::showPromptIfAvailable)
                                is UpdateState.Available -> SettingsTextAction(stringResource(R.string.update), tokens.accent, onUpdateAction)
                                else -> SettingsTextAction(stringResource(R.string.check), tokens.accent, onUpdateAction)
                            }
                        },
                    )
                }
            }
            if (section == SettingsPage.UPDATES) item {
                SettingsSection(stringResource(R.string.about)) {
                    SettingsRow(Icons.Rounded.MusicNote, stringResource(R.string.app_name),
                        "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})") {}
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
                    if (!graph.updater.enabled) {
                        SettingsDivider()
                        SettingsRow(Icons.Rounded.Update, stringResource(R.string.row_updates_disabled),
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
    if (showAppIconPicker) {
        AppIconPicker(
            activeStyle = theme.appIconStyle,
            onSelectStyle = { chosen ->
                app.mooziac.core.data.AppIconManager.apply(context, chosen)
                scope.launch { graph.prefs.setAppIconStyle(chosen) }
            },
            onDismiss = { showAppIconPicker = false },
        )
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
            cdStyle = theme.cdStyle,
            artworkUrl = playerState.currentTrack?.let { ArtworkUrl.highRes(it.artworkUrl, it.id, 480) },
            meshColors = playerState.meshColors,
            onSelectTheme = { chosen -> scope.launch { graph.prefs.setNowPlayingTheme(chosen) } },
            onDismiss = { showThemePicker = false },
        )
    }
    if (showCdStylePicker) {
        val playerState by graph.player.displayState.collectAsState()
        CdStylePicker(
            activeStyle = theme.cdStyle,
            artworkUrl = playerState.currentTrack?.let { ArtworkUrl.highRes(it.artworkUrl, it.id, 480) },
            meshColors = playerState.meshColors,
            onSelectStyle = { chosen -> scope.launch { graph.prefs.setCdStyle(chosen) } },
            onDismiss = { showCdStylePicker = false },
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
    SettingsRow(Icons.Rounded.Lyrics, "Lyrics style", current.title, onClick = { visible = true }) { SettingsChevron() }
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
    SettingsRow(Icons.Rounded.PlayCircle, "Button animation", current.title, onClick = { visible = true }) {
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
        nowPlayingThemeStyle(theme.nowPlayingTheme, meshColors, theme.pureOledBlack, cdStyle = theme.cdStyle)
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
    enabled: Boolean = true,
    trailing: @Composable () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val base = Modifier
        .fillMaxWidth()
        .heightIn(min = 50.dp)
        .alpha(if (enabled) 1f else 0.42f)
    val mod = (if (enabled && onClick != null) base.clickable { haptics.click(); onClick() } else base)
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
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 132.dp),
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
        SettingsPage.LANGUAGE -> Icons.Rounded.TextFields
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
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val matches = remember(query, context) { matchingPages(query, context) }
    if (matches.isEmpty()) {
        Text(stringResource(R.string.no_matching_settings), color = tokens.textSecondary, modifier = Modifier.padding(16.dp))
        return
    }
    if (query.isNotBlank()) {
        Column(Modifier.clip(RoundedCornerShape(18.dp)).background(tokens.glassFill)) {
            matches.forEachIndexed { index, (page, detail) ->
                if (index > 0) SettingsDivider()
                SettingsRow(page.icon, stringResource(page.titleRes), detail, onClick = { open(page) }) { SettingsChevron() }
            }
        }
        return
    }
    val groups = listOf(
        "Core" to listOf(SettingsPage.ACCOUNT, SettingsPage.APPEARANCE, SettingsPage.AUDIO, SettingsPage.SPACES),
        "Experience & Library" to listOf(SettingsPage.LANGUAGE, SettingsPage.STORAGE, SettingsPage.CONTROLS, SettingsPage.SOCIAL),
        "System" to listOf(SettingsPage.PRIVACY, SettingsPage.PERFORMANCE, SettingsPage.UPDATES),
    )
    Column {
        groups.forEach { (title, pages) ->
            SettingsSection(title = title) {
                pages.forEachIndexed { index, page ->
                    if (index > 0) SettingsDivider()
                    SettingsRow(page.icon, stringResource(page.titleRes), onClick = { open(page) }) { SettingsChevron() }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun <T> ChoiceRow(
    title: String, icon: ImageVector, value: T, choices: List<T>,
    label: (T) -> String, hint: String? = null,
    valueLabel: (T) -> String = label, choose: (T) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    var visible by rememberSaveable { mutableStateOf(false) }
    SettingsRow(icon, title, onClick = { visible = true }) { SettingsValueChevron(valueLabel(value)) }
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
        ChoiceRow("Wi-Fi quality", Icons.Rounded.Wifi, options.wifi, AudioQuality.entries, { it.label }, hint, valueLabel = { it.shortLabel }) {
            graph.media.update { copy(wifi = it) }
        }
        SettingsDivider()
        ChoiceRow("Mobile quality", Icons.Rounded.GraphicEq, options.mobile, AudioQuality.entries, { it.label }, hint, valueLabel = { it.shortLabel }) {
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
    ExternalLosslessSettings(graph)
}

@Composable
private fun ExternalLosslessSettings(graph: AppGraph) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val tokens = LocalMooziacTokens.current
    val colors = mooziacSwitchColors(tokens)
    var enabled by remember { mutableStateOf(app.mooziac.core.stream.ExternalAudioProvider.isEnabled(context)) }
    var saavnEnabled by remember { mutableStateOf(app.mooziac.core.stream.JioSaavnProvider.isEnabled(context)) }
    var wifiOnly by remember { mutableStateOf(app.mooziac.core.stream.ExternalAudioProvider.isWifiOnly(context)) }
    var strictAddonOnly by remember { mutableStateOf(app.mooziac.core.stream.ExternalAudioProvider.isStrictAddonOnly(context)) }
    var addons by remember { mutableStateOf(app.mooziac.core.stream.ExternalAudioProvider.listAddons(context)) }
    var showAddDialog by remember { mutableStateOf(false) }
    var testingId by remember { mutableStateOf<String?>(null) }
    val statusMap = remember { androidx.compose.runtime.mutableStateMapOf<String, String>() }

    fun persistAddons(updated: List<app.mooziac.core.stream.AudioAddon>) {
        addons = updated
        app.mooziac.core.stream.ExternalAudioProvider.saveAddons(context, updated)
    }

    SettingsSection("Lossless Addons & Sources") {
        SettingsRow(
            icon = Icons.Rounded.GraphicEq,
            title = "JioSaavn 320 kbps",
            subtitle = "⚠ May change song version · Off by default",
        ) {
            Switch(
                checked = saavnEnabled,
                onCheckedChange = { on ->
                    saavnEnabled = on
                    app.mooziac.core.stream.JioSaavnProvider.setEnabled(context, on)
                },
                colors = colors,
            )
        }
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.GraphicEq,
            title = "Enable Addon Sources",
            subtitle = "Starts on YouTube, upgrades to FLAC/ALAC in priority order",
        ) {
            Switch(
                checked = enabled,
                onCheckedChange = { on ->
                    enabled = on
                    app.mooziac.core.stream.ExternalAudioProvider.setEnabled(context, on)
                },
                colors = colors,
            )
        }
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.Wifi,
            title = "Upgrade on Wi-Fi Only",
            subtitle = "Avoids mobile data for large Hi-Res FLAC tracks",
        ) {
            Switch(
                checked = wifiOnly,
                onCheckedChange = { on ->
                    wifiOnly = on
                    app.mooziac.core.stream.ExternalAudioProvider.setWifiOnly(context, on)
                },
                colors = colors,
            )
        }
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.GraphicEq,
            title = "Strict Addon Priority",
            subtitle = "Skip JioSaavn fallback when an addon is enabled (falls back to YouTube only)",
        ) {
            Switch(
                checked = strictAddonOnly,
                onCheckedChange = { on ->
                    strictAddonOnly = on
                    app.mooziac.core.stream.ExternalAudioProvider.setStrictAddonOnly(context, on)
                },
                colors = colors,
            )
        }
        addons.forEachIndexed { idx, addon ->
            SettingsDivider()
            val maskedUrl = remember(addon.url) {
                addon.url.replace(Regex("/addon/([^/?#]+)")) { m ->
                    val raw = m.groupValues[1]
                    if (raw.equals("manifest.json", ignoreCase = true) || raw.length < 10) m.value
                    else "/addon/${raw.take(6)}••••${raw.takeLast(4)}"
                }
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.GraphicEq,
                        contentDescription = null,
                        tint = tokens.textSecondary,
                        modifier = Modifier.size(21.dp),
                    )
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = addon.name + if (addon.version.isNotBlank()) " v${addon.version}" else "",
                            color = tokens.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val rt = app.mooziac.core.stream.ExternalAudioProvider.runtimeStatus(addon.id)
                        val rtText = statusMap[addon.id] ?: rt?.let {
                            val prefix = if (it.ok) "Connected" else "Last error"
                            if (it.latencyMs > 0) "$prefix · ${it.message} (${it.latencyMs}ms)" else "$prefix · ${it.message}"
                        } ?: maskedUrl
                        Text(
                            text = rtText,
                            color = when {
                                rtText.startsWith("Connected") -> tokens.accent
                                rtText.startsWith("Failed") || rtText.startsWith("Last error") -> SettingsDestructive
                                else -> tokens.textSecondary
                            },
                            fontSize = 12.sp,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Switch(
                        checked = addon.enabled,
                        onCheckedChange = { on ->
                            persistAddons(addons.map { if (it.id == addon.id) it.copy(enabled = on) else it })
                        },
                        colors = colors,
                    )
                }
                Spacer(Modifier.height(10.dp))
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 33.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (testingId == addon.id) "Testing…" else "Test",
                        color = tokens.accent,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(tokens.accent.copy(alpha = 0.14f))
                            .clickable {
                                if (testingId != null) return@clickable
                                testingId = addon.id
                                scope.launch {
                                    val res = app.mooziac.core.stream.ExternalAudioProvider.testAddon(addon, graph.httpClient)
                                    testingId = null
                                    statusMap[addon.id] = res.fold(
                                        onSuccess = { (ms, name) -> "Connected · $name ($ms ms)" },
                                        onFailure = { "Failed: ${it.message ?: "unreachable"}" },
                                    )
                                }
                            }
                            .padding(horizontal = 14.dp, vertical = 6.dp),
                    )
                    if (idx > 0) {
                        Text(
                            text = "↑ Up",
                            color = tokens.textSecondary,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(tokens.fieldFill)
                                .clickable {
                                    val copy = addons.toMutableList()
                                    val item = copy.removeAt(idx)
                                    copy.add(idx - 1, item)
                                    persistAddons(copy)
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }
                    if (idx < addons.lastIndex) {
                        Text(
                            text = "↓ Down",
                            color = tokens.textSecondary,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(tokens.fieldFill)
                                .clickable {
                                    val copy = addons.toMutableList()
                                    val item = copy.removeAt(idx)
                                    copy.add(idx + 1, item)
                                    persistAddons(copy)
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }
                    Text(
                        text = "Remove",
                        color = SettingsDestructive,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(SettingsDestructive.copy(alpha = 0.12f))
                            .clickable {
                                statusMap.remove(addon.id)
                                persistAddons(addons.filterNot { it.id == addon.id })
                            }
                            .padding(horizontal = 14.dp, vertical = 6.dp),
                    )
                }
            }
        }
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.Link,
            title = "Add Custom Addon",
            subtitle = "Supports manifest.json or base HTTPS URL (empty by default)",
            onClick = { showAddDialog = true },
        ) { SettingsChevron() }
    }

    if (showAddDialog) {
        var urlInput by remember { mutableStateOf("") }
        var tokenInput by remember { mutableStateOf("") }
        var authHeaderInput by remember { mutableStateOf("") }
        var authQueryInput by remember { mutableStateOf("") }
        var adding by remember { mutableStateOf(false) }
        var addErr by remember { mutableStateOf<String?>(null) }
        AlertDialog(
            onDismissRequest = { if (!adding) showAddDialog = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            textContentColor = tokens.textPrimary,
            title = { Text("Add Custom Addon") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        "Paste an HTTPS manifest.json or base URL for your own lossless server (e.g. Navidrome / Jellyfin bridge) or http://127.0.0.1:8765 for local ADB testing.",
                        color = tokens.textSecondary,
                        fontSize = 12.sp,
                    )
                    OutlinedTextField(
                        value = urlInput,
                        onValueChange = { urlInput = it; addErr = null },
                        singleLine = true,
                        label = { Text("Addon URL (manifest.json or base URL)") },
                    )
                    OutlinedTextField(
                        value = tokenInput,
                        onValueChange = { tokenInput = it },
                        singleLine = true,
                        label = { Text("API Key / Token (optional)") },
                    )
                    OutlinedTextField(
                        value = authHeaderInput,
                        onValueChange = { authHeaderInput = it },
                        singleLine = true,
                        label = { Text("Auth Header (optional, e.g. X-API-Key)") },
                    )
                    OutlinedTextField(
                        value = authQueryInput,
                        onValueChange = { authQueryInput = it },
                        singleLine = true,
                        label = { Text("Query Param (optional, e.g. api_key)") },
                    )
                    if (addErr != null) {
                        Text(addErr!!, color = SettingsDestructive, fontSize = 12.sp)
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !adding && urlInput.isNotBlank(),
                    onClick = {
                        adding = true
                        addErr = null
                        scope.launch {
                            val res = app.mooziac.core.stream.ExternalAudioProvider.inspectAddon(
                                rawUrl = urlInput,
                                token = tokenInput,
                                httpClient = graph.httpClient,
                                authHeader = authHeaderInput,
                                authQueryParam = authQueryInput,
                            )
                            adding = false
                            res.fold(
                                onSuccess = { addon ->
                                    persistAddons(addons + addon)
                                    if (!enabled) {
                                        enabled = true
                                        app.mooziac.core.stream.ExternalAudioProvider.setEnabled(context, true)
                                    }
                                    showAddDialog = false
                                    Toast.makeText(context, "Added ${addon.name}", Toast.LENGTH_SHORT).show()
                                },
                                onFailure = {
                                    addErr = it.message ?: "Could not reach addon"
                                },
                            )
                        }
                    },
                ) { Text(if (adding) "Checking…" else "Add", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(enabled = !adding, onClick = { showAddDialog = false }) {
                    Text("Cancel", color = tokens.textSecondary)
                }
            },
        )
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
            "Selects the source quality for new audio downloads. Available rates depend on the source.",
            valueLabel = { it.shortLabel }) {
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
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.Download,
            title = "Export Settings Backup (JSON)",
            subtitle = "Saves non-secret preferences & exclusions to Downloads",
            onClick = {
                scope.launch(Dispatchers.IO) {
                    val safePrefs = mapOf(
                        "romanize_lyrics" to context.getSharedPreferences("mooziac_lyrics_prefs", android.content.Context.MODE_PRIVATE)
                            .getBoolean("romanize_lyrics", false).toString(),
                        "autoeq_preset" to (context.getSharedPreferences("mooziac_audio_prefs", android.content.Context.MODE_PRIVATE)
                            .getString("autoeq_preset", "flat") ?: "flat"),
                    )
                    val json = app.mooziac.core.data.SettingsBackupManager.exportJson(
                        preferences = safePrefs,
                        excludedSongIds = emptySet(),
                        excludedArtists = emptySet(),
                    )
                    val out = java.io.File(context.getExternalFilesDir(null) ?: context.filesDir, "mooziac-settings-backup.json")
                    out.writeText(json)
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "Saved backup: ${out.name}", Toast.LENGTH_SHORT).show()
                    }
                }
            },
            trailing = { SettingsValueChevron("Export") },
        )
        SettingsDivider()
        SettingsRow(
            icon = Icons.Rounded.Update,
            title = "Import Settings Backup (JSON)",
            subtitle = "Restores saved non-secret preferences from backup",
            onClick = {
                scope.launch(Dispatchers.IO) {
                    val src = java.io.File(context.getExternalFilesDir(null) ?: context.filesDir, "mooziac-settings-backup.json")
                    val msg = if (!src.isFile) {
                        "No backup found yet"
                    } else {
                        runCatching {
                            val payload = app.mooziac.core.data.SettingsBackupManager.importJson(src.readText())
                            payload.preferences["romanize_lyrics"]?.toBooleanStrictOrNull()?.let { r ->
                                context.getSharedPreferences("mooziac_lyrics_prefs", android.content.Context.MODE_PRIVATE)
                                    .edit().putBoolean("romanize_lyrics", r).apply()
                            }
                            payload.preferences["autoeq_preset"]?.let { pid ->
                                context.getSharedPreferences("mooziac_audio_prefs", android.content.Context.MODE_PRIVATE)
                                    .edit().putString("autoeq_preset", pid).apply()
                                app.mooziac.core.playback.AutoEqPreset.builtIn.firstOrNull { it.id == pid }?.let { preset ->
                                    app.mooziac.core.playback.EqSettings.load(context)
                                    app.mooziac.core.playback.EqSettings.enabled = preset.id != "flat"
                                    for (i in 0 until minOf(app.mooziac.core.playback.EqSettings.BANDS, preset.gainsDb10Band.size)) {
                                        app.mooziac.core.playback.EqSettings.gains[i] = preset.gainsDb10Band[i]
                                    }
                                    app.mooziac.core.playback.EqSettings.save(context)
                                }
                            }
                            "Backup restored"
                        }.getOrElse { "Invalid backup file" }
                    }
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
                    }
                }
            },
            trailing = { SettingsValueChevron("Import") },
        )
    }
}
