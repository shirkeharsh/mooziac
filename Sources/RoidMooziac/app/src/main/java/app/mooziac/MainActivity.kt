package app.mooziac

import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.snapshotFlow
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Rational
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.core.spring
import kotlin.math.abs
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import kotlinx.coroutines.launch
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.ThemeSettings
import app.mooziac.core.permissions.AppPermissions
import app.mooziac.core.update.REVIEW_UPDATE
import app.mooziac.ui.chrome.rememberJamActions
import app.mooziac.ui.chrome.AppUpdateDialog
import app.mooziac.ui.chrome.ChristmasGiftDialog
import app.mooziac.ui.chrome.FloatingGlassNavBar
import app.mooziac.ui.chrome.FloatingMiniPlayer
import app.mooziac.ui.chrome.MiniPlayerDock
import app.mooziac.ui.chrome.MovingMiniPlayer
import app.mooziac.ui.chrome.rememberMiniPlayerCover
import app.mooziac.ui.chrome.MooziacTab
import app.mooziac.ui.player.NowPlayingSheet
import app.mooziac.ui.player.PlayerMenu
import app.mooziac.ui.player.PlayerOptionsSheet
import app.mooziac.ui.screens.BrowseScreen
import app.mooziac.ui.screens.HistoryScreen
import app.mooziac.ui.screens.HomeScreen
import app.mooziac.ui.screens.JamScreen
import app.mooziac.ui.screens.LibraryScreen
import app.mooziac.ui.screens.SearchScreen
import app.mooziac.ui.screens.SettingsScreen
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.LocalPageLiquidState
import app.mooziac.ui.theme.MooziacAppBackdrop
import app.mooziac.ui.theme.MooziacTheme
import app.mooziac.ui.youtube.FloatingYouTubeVideo
import app.mooziac.ui.youtube.YouTubeHomeScreen
import app.mooziac.ui.youtube.YouTubeWatchSheet
import app.mooziac.core.data.toMooziacTrack
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import io.github.fletchmckee.liquid.liquefiable
import io.github.fletchmckee.liquid.rememberLiquidState
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first

class MainActivity : ComponentActivity() {

    override fun attachBaseContext(newBase: android.content.Context) {
        val tag = newBase.getSharedPreferences("app_locale", android.content.Context.MODE_PRIVATE)
            .getString("locale_tag", "").orEmpty()
        if (tag.isNotBlank() && android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.TIRAMISU) {
            val locale = java.util.Locale.forLanguageTag(tag)
            java.util.Locale.setDefault(locale)
            val cfg = android.content.res.Configuration(newBase.resources.configuration)
            cfg.setLocale(locale)
            super.attachBaseContext(newBase.createConfigurationContext(cfg))
        } else {
            super.attachBaseContext(newBase)
        }
    }

    private val reviewLounge = MutableStateFlow(false)
    private val pendingJamCode = MutableStateFlow<String?>(null)
    private val isInPip = MutableStateFlow(false)

    private val pendingDownloads = mutableListOf<() -> Unit>()

    private val permissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            val actions = pendingDownloads.toList()
            pendingDownloads.clear()
            if (actions.isNotEmpty()) {
                if (AppPermissions.canSaveFiles(this)) {
                    actions.forEach { it() }
                } else {
                    Toast.makeText(this, "Storage permission is needed to download", Toast.LENGTH_LONG).show()
                }
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { it.remove() }
        }
        enableEdgeToEdge()
        if (savedInstanceState == null) {
            val missing = AppPermissions.missingOnLaunch(this)
            if (missing.isNotEmpty()) permissionLauncher.launch(missing)
        }
        handleLaunchIntent(intent)

        val graph = (application as MooziacApp).graph

        graph.ytDlp.permissionGate = { action ->
            val missing = AppPermissions.missingForDownload(this)
            if (missing.isEmpty()) {
                action()
            } else {
                pendingDownloads += action
                permissionLauncher.launch(missing)
            }
        }

        setContent {
            val themeSettings by graph.prefs.themeFlow.collectAsState(initial = ThemeSettings())
            val playbackPrefs by graph.prefs.playbackFlow.collectAsState(initial = app.mooziac.core.data.PlaybackPrefs())
            val youtubeMode by graph.player.youtubeMode.collectAsState()
            LaunchedEffect(Unit) {
                graph.appCloseSignal.collect {
                    if (!graph.prefs.backgroundPlaybackCache) {
                        finishAndRemoveTask()
                    }
                }
            }
            val playerState by graph.player.displayState.collectAsState()
            val inPipMode by isInPip.collectAsState()
            val lowPower by graph.prefs.lowPower.collectAsState()
            val reduceMotion = lowPower || playbackPrefs.reducedMotion
            val jamCodePrompt by pendingJamCode.collectAsState()
            val bgBackdrop = rememberLayerBackdrop()
            val chromeBackdrop = rememberLayerBackdrop()
            val pageLiquidState = rememberLiquidState()

            val mainTabs = MooziacTab.entries
            val initialTab = remember {
                val prefTab = kotlinx.coroutines.runBlocking {
                    graph.prefs.playbackFlow.first().defaultLaunchTab
                }
                val targetName = if (prefTab == "LAST") graph.prefs.lastTabName() else prefTab
                mainTabs.firstOrNull { it.name == targetName } ?: MooziacTab.BROWSE
            }
            var selectedTab by remember { mutableStateOf(initialTab) }
            var previousMainTab by remember {
                mutableStateOf(if (initialTab != MooziacTab.SEARCH) initialTab else MooziacTab.BROWSE)
            }
            var showHistory by remember(selectedTab) { mutableStateOf(false) }
            var showSettings by remember { mutableStateOf(false) }
            var settingsStart by remember { mutableStateOf<app.mooziac.ui.screens.SettingsPage?>(null) }
            var searchPlaylist by remember { mutableStateOf<Long?>(null) }
            var playerMenu by remember(youtubeMode, playerState.isYouTubePlayback, playerState.currentTrack != null) { mutableStateOf<PlayerMenu?>(null) }
            var nowPlayingExpanded by remember { mutableStateOf(false) }
            LaunchedEffect(playbackPrefs.keepScreenOn, nowPlayingExpanded) {
                if (playbackPrefs.keepScreenOn && nowPlayingExpanded) {
                    window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            }

            val launchRoom by graph.openVideoRoom.collectAsState()
            LaunchedEffect(launchRoom) {
                if (launchRoom) {
                    nowPlayingExpanded = false
                    selectedTab = MooziacTab.JAM
                    graph.openVideoRoom.value = false
                }
            }
            val review by reviewLounge.collectAsState()
            LaunchedEffect(review) {
                if (!review) return@LaunchedEffect
                reviewLounge.value = false
                if (!graph.jamClient.snapshot.value.isHost) return@LaunchedEffect
                graph.player.switchMode(false)
                app.mooziac.ui.screens.openDetail = null
                app.mooziac.ui.screens.openMood = null
                playerMenu = null
                showSettings = false
                nowPlayingExpanded = false
                selectedTab = MooziacTab.JAM
            }
            val pagerState = rememberPagerState(
                initialPage = mainTabs.indexOf(initialTab).coerceAtLeast(0),
            ) { mainTabs.size }
            LaunchedEffect(selectedTab) {
                graph.prefs.setLastTabName(selectedTab.name)
                if (selectedTab != MooziacTab.SEARCH) previousMainTab = selectedTab
                val idx = mainTabs.indexOf(selectedTab)
                if (abs(pagerState.currentPage - idx) > 1) {
                    pagerState.scrollToPage(idx)
                } else if (pagerState.currentPage != idx || pagerState.currentPageOffsetFraction != 0f) {
                    pagerState.animateScrollToPage(
                        page = idx,
                        animationSpec = spring(dampingRatio = 1f, stiffness = 360f),
                    )
                }
            }

            val focus = androidx.compose.ui.platform.LocalFocusManager.current
            LaunchedEffect(playerState.currentTrack == null) {
                if (playerState.currentTrack == null) nowPlayingExpanded = false
            }
            LaunchedEffect(nowPlayingExpanded, selectedTab) {
                if (nowPlayingExpanded || selectedTab != MooziacTab.SEARCH) focus.clearFocus()
            }

            BackHandler(enabled = nowPlayingExpanded) {
                nowPlayingExpanded = false
            }
            BackHandler(enabled = showSettings && !nowPlayingExpanded) {
                showSettings = false
            }
            BackHandler(enabled = showHistory && !youtubeMode && !showSettings && !nowPlayingExpanded) {
                showHistory = false
            }
            BackHandler(enabled = selectedTab == MooziacTab.SEARCH && !youtubeMode && !showSettings && !nowPlayingExpanded) {
                selectedTab = previousMainTab
            }

            LaunchedEffect(themeSettings.themeMode, nowPlayingExpanded) {
                val useLightBars = themeSettings.themeMode == MooziacThemeMode.CRYSTAL_GLASS && !nowPlayingExpanded
                enableEdgeToEdge(
                    statusBarStyle = if (useLightBars) {
                        SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    },
                    navigationBarStyle = if (useLightBars) {
                        SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    },
                )
            }

            LaunchedEffect(Unit) {
                graph.prefs.migrateProgressStyle()
            }

            var showDiscordInvitePopup by remember { mutableStateOf(false) }
            var showReplay26 by remember {
                mutableStateOf(
                    intent?.getBooleanExtra(app.mooziac.core.greeting.ReplayReadyNotifier.EXTRA_OPEN_REPLAY, false) == true,
                )
            }
            LaunchedEffect(Unit) {
                if (showReplay26) {
                    intent?.removeExtra(app.mooziac.core.greeting.ReplayReadyNotifier.EXTRA_OPEN_REPLAY)
                    app.mooziac.ui.replay.ReplayCacheManager.markOpened(this@MainActivity)
                }
            }
            LaunchedEffect(Unit) {
                if (!graph.prefs.discordFirstLaunchPopupShown) {
                    graph.prefs.discordFirstLaunchPopupShown = true
                    showDiscordInvitePopup = true
                }
            }

            // Cache-first Replay '26 preparation after initial UI settles
            LaunchedEffect(Unit) {
                app.mooziac.core.greeting.NewYearGreetingNotifier.maybeSend(this@MainActivity)
                kotlinx.coroutines.delay(1_800L)
                app.mooziac.ui.replay.ReplayCacheManager.prepareIfNeeded(this@MainActivity, graph.db, graph.streamResolver)
            }

            LaunchedEffect(Unit) {
                val tok = graph.prefs.discordToken
                if (!tok.isNullOrBlank()) {
                    graph.discordClient.connect(tok)
                }
                if (graph.updater.enabled && !graph.prefs.lowPower.value && graph.prefs.autoUpdateFlow.first()) {
                    graph.updater.checkForUpdates(auto = true)
                }
            }

            if (inPipMode) {
                PipVideoSurface(controller = graph.player.controller)
                return@setContent
            }

            MooziacTheme(
                settings = themeSettings,
                fonts = graph.fonts,
                lowPower = reduceMotion,
                ambientColors = playerState.meshColors,
                backdrop = bgBackdrop,
                liquidState = pageLiquidState,
            ) {
                val tokens = LocalMooziacTokens.current
                val liveGlass = app.mooziac.ui.theme.isDeviceGlassCapable()
                val detailShowing = app.mooziac.ui.screens.openDetail != null
                LaunchedEffect(detailShowing) { if (detailShowing) focus.clearFocus() }
                app.mooziac.ui.screens.MoodHost(graph)
                app.mooziac.ui.screens.SongMenuHost(graph)
                app.mooziac.ui.screens.EqualizerHost()
                app.mooziac.ui.screens.DownloadDeletionHost(graph)
                if (showDiscordInvitePopup) {
                    val discordScope = rememberCoroutineScope()
                    AlertDialog(
                        onDismissRequest = { showDiscordInvitePopup = false },
                        titleContentColor = tokens.textPrimary,
                        textContentColor = tokens.textSecondary,
                        title = { Text("Join the Mooziac Discord") },
                        text = {
                            Text("Get release alerts, share feedback, and hang out with other Mooziac listeners.")
                        },
                        confirmButton = {
                            Button(
                                onClick = {
                                    showDiscordInvitePopup = false
                                    discordScope.launch {
                                        app.mooziac.core.discord.DiscordInviteResolver.openInvite(this@MainActivity, graph.httpClient)
                                    }
                                },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = Color(0xFF5865F2),
                                    contentColor = Color.White,
                                ),
                            ) {
                                Text("Join Discord")
                            }
                        },
                        dismissButton = {
                            TextButton(onClick = { showDiscordInvitePopup = false }) {
                                Text("Maybe Later", color = tokens.textSecondary)
                            }
                        },
                    )
                }
                val hasTrack = playerState.currentTrack != null
                val musicActive = hasTrack && !youtubeMode && !playerState.isYouTubePlayback
                val jamRoom by graph.jamClient.snapshot.collectAsState()
                val hideMiniPlayerForLounge = selectedTab == MooziacTab.JAM && !showSettings && !detailShowing && jamRoom.joined
                val dock = remember(graph.player) { MiniPlayerDock(graph.player) }
                LaunchedEffect(musicActive) {
                    if (!musicActive) dock.move?.let(dock::finish)
                }
                val cover = rememberMiniPlayerCover(playerState.currentTrack.takeIf { musicActive })
                val spaces by graph.spaces.layouts.collectAsState()
                LaunchedEffect(spaces.adaptive, playerState.isMiniPlayerDocked, dock.explore) {
                    if (!spaces.adaptive && playerState.isMiniPlayerDocked && !dock.explore) {
                        graph.player.setMiniPlayerDocked(false)
                    }
                }
                val canDock = !detailShowing && !showHistory && !showSettings &&
                    (selectedTab == MooziacTab.HOME && spaces.adaptive || selectedTab == MooziacTab.BROWSE)
                val dockVisible = canDock && dock.explore == (selectedTab == MooziacTab.BROWSE) &&
                    (dock.explore || spaces.playback.playerSlot != null)
                val hasMiniPlayer = musicActive && (!playerState.isMiniPlayerDocked || !dockVisible)
                val inYouTubeShorts = youtubeMode && !showSettings &&
                    graph.ytFeed.activeTab.value == app.mooziac.core.youtube.YouTubeFeedState.TAB_SHORTS &&
                    graph.ytFeed.activeSearch.value == null
                val sheetShowing = nowPlayingExpanded && hasTrack && youtubeMode == playerState.isYouTubePlayback
                val floatingVideo = youtubeMode && playerState.isYouTubePlayback && hasTrack &&
                    !sheetShowing && !inYouTubeShorts
                val appleSheetEasing = remember { CubicBezierEasing(0.32f, 0.72f, 0f, 1f) }
                val bottomPadding = when {
                    showSettings && hasMiniPlayer -> 104.dp
                    showSettings -> 28.dp
                    hasMiniPlayer -> 168.dp
                    else -> 96.dp
                }

                Box(modifier = Modifier.fillMaxSize()) {
                    // Main content + backdrop recorded into chromeBackdrop & pageLiquidState for floating glass chrome
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .then(if (liveGlass && !youtubeMode && !showSettings) Modifier.liquefiable(pageLiquidState) else Modifier)
                            .then(if (liveGlass && (hasMiniPlayer || dock.move != null)) Modifier.layerBackdrop(chromeBackdrop) else Modifier),
                    ) {
                        // Layer 1: Mooziac Theme Gradient / Ambient Artwork Backdrop captured into bgBackdrop
                        MooziacAppBackdrop(
                            themeMode = themeSettings.themeMode,
                            ambientColors = playerState.meshColors,
                            accent = tokens.accent,
                            modifier = if (liveGlass) Modifier.layerBackdrop(bgBackdrop) else Modifier,
                        )

                        // Layer 2: Smooth Apple Music Animated Screen Transitions
                        if (showSettings) {
                            SettingsScreen(
                                initialPage = settingsStart,
                                graph = graph,
                                bottomInsetPadding = bottomPadding,
                                handleBack = !nowPlayingExpanded,
                                onBack = { showSettings = false },
                                onOpenJam = {
                                    graph.player.switchMode(false)
                                    showSettings = false
                                    selectedTab = MooziacTab.JAM
                                },
                            )
                        } else if (youtubeMode) {
                            YouTubeHomeScreen(
                                graph = graph,
                                bottomInsetPadding = if (inYouTubeShorts) 0.dp else 24.dp,
                                watchExpanded = sheetShowing,
                                floatingVideo = floatingVideo,
                                onOpenSettings = { settingsStart = null; showSettings = true },
                                onWatchVideo = { video, list, start ->
                                    val q = list.map { it.toMooziacTrack() }
                                    if (start != null) graph.player.playHomeVideo(video.toMooziacTrack(), q, start)
                                    else graph.player.playTrack(video.toMooziacTrack(), q, videoMode = true)
                                    nowPlayingExpanded = true
                                },
                            )
                        } else {
                            // Keep adjacent screens warm for instant bottom bar navigation (unless low power).
                            HorizontalPager(
                                state = pagerState,
                                userScrollEnabled = false,
                                beyondViewportPageCount = if (lowPower) 0 else 1,
                                modifier = Modifier.fillMaxSize(),
                            ) { page ->
                                when (mainTabs[page]) {
                                    MooziacTab.HOME -> HomeScreen(
                                        graph = graph,
                                        floating = hasMiniPlayer,
                                        selected = selectedTab == MooziacTab.HOME,
                                        active = selectedTab == MooziacTab.HOME && !sheetShowing && playerMenu == null &&
                                            !detailShowing && app.mooziac.ui.screens.openMood == null,
                                        onOpenSettings = { settingsStart = null; showSettings = true },
                                        onExplore = { selectedTab = MooziacTab.BROWSE },
                                        onOpenYouTube = { graph.player.switchMode(true) },
                                        onOpenLounge = { selectedTab = MooziacTab.JAM },
                                        onWatch = { video, videos, position ->
                                            graph.player.playHomeVideo(video.toMooziacTrack(), videos.map { it.toMooziacTrack() }, position)
                                            nowPlayingExpanded = true
                                        },
                                        dock = dock,
                                        playerCover = cover,
                                        onExpandPlayer = { nowPlayingExpanded = true },
                                        onOpenOptions = { playerMenu = PlayerMenu.OPTIONS },
                                        onOpenReplay = {
                                            if (playerState.isPlaying) runCatching { graph.player.togglePlayPause() }
                                            app.mooziac.ui.replay.ReplayCacheManager.markOpened(this@MainActivity)
                                            showReplay26 = true
                                        },
                                    )
                                    MooziacTab.BROWSE -> if (showHistory) {
                                        HistoryScreen(graph, bottomPadding, onBack = { showHistory = false }) { video, queue ->
                                            graph.player.playTrack(video, queue, videoMode = true)
                                            nowPlayingExpanded = true
                                        }
                                    } else BrowseScreen(
                                        graph, bottomPadding, dock, cover,
                                        onHistory = { showHistory = true },
                                        onOpenLibrary = { searchPlaylist = it; selectedTab = MooziacTab.LIBRARY },
                                        active = selectedTab == MooziacTab.BROWSE && !sheetShowing && !detailShowing && playerMenu == null,
                                        onExpand = { nowPlayingExpanded = true },
                                        onOptions = { playerMenu = PlayerMenu.OPTIONS },
                                        onOpenSettings = { settingsStart = null; showSettings = true },
                                    )
                                    MooziacTab.LIBRARY -> LibraryScreen(
                                        graph, bottomPadding, selected = selectedTab == MooziacTab.LIBRARY,
                                        requestedPlaylist = searchPlaylist, playlistOpened = { searchPlaylist = null },
                                    ) { video, queue ->
                                        graph.player.playTrack(video, queue, videoMode = true)
                                        nowPlayingExpanded = true
                                    }
                                    MooziacTab.JAM -> JamScreen(
                                        graph, bottomPadding,
                                        active = selectedTab == MooziacTab.JAM && !pagerState.isScrollInProgress &&
                                            !sheetShowing && !detailShowing && playerMenu == null,
                                        onOpenSettings = { settingsStart = null; showSettings = true },
                                    )
                                    MooziacTab.SEARCH -> SearchScreen(
                                        graph, bottomPadding, active = selectedTab == MooziacTab.SEARCH,
                                        openSettings = { settingsStart = it; showSettings = true },
                                        openPlaylist = { searchPlaylist = it; selectedTab = MooziacTab.LIBRARY },
                                        onOpenVideoInForYou = { videoTrack ->
                                            graph.player.playTrackWithRadio(videoTrack)
                                            graph.player.setMiniPlayerDocked(true)
                                            selectedTab = MooziacTab.HOME
                                        },
                                    )
                                }
                            }
                        }
                        // Keep details in the same window, below both the floating bar and Now Playing.
                        app.mooziac.ui.screens.DetailHost(
                            graph = graph,
                            showMiniPlayer = hasMiniPlayer,
                            handleBack = !sheetShowing,
                        )
                    }

                    // Floating Bottom Chrome over chromeBackdrop & pageLiquidState
                    if (!youtubeMode) {
                        CompositionLocalProvider(
                            LocalLayerBackdrop provides chromeBackdrop,
                            LocalPageLiquidState provides pageLiquidState,
                        ) {
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .navigationBarsPadding()
                                    .padding(bottom = 12.dp),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                if (musicActive && !hideMiniPlayerForLounge && (!showSettings || hasMiniPlayer)) {
                                    // Keep a non-interactive landing spot above navigation for the return trip.
                                    Box(
                                        Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(62.dp)
                                            .onGloballyPositioned { layout ->
                                                dock.bar = Rect(layout.positionInRoot(), Size(
                                                    layout.size.width.toFloat(), layout.size.height.toFloat(),
                                                ))
                                            },
                                    ) {
                                        if (hasMiniPlayer && dock.move == null) {
                                            FloatingMiniPlayer(
                                                state = playerState,
                                                player = graph.player,
                                                cover = cover,
                                                docked = false,
                                                onExpand = { nowPlayingExpanded = true },
                                                onOpenOptions = { playerMenu = PlayerMenu.OPTIONS },
                                                canDock = canDock,
                                                onMove = {
                                                    if (canDock) {
                                                        val restoring = playerState.isMiniPlayerDocked && !dock.explore && selectedTab == MooziacTab.HOME
                                                        if (playerState.isMiniPlayerDocked) graph.player.setMiniPlayerDocked(false)
                                                        if (restoring) return@FloatingMiniPlayer
                                                        if (selectedTab == MooziacTab.BROWSE) {
                                                            dock.exploreRequested = true
                                                        } else {
                                                            dock.start(true, animate = !lowPower, inExplore = false)
                                                        }
                                                    }
                                                },
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        }
                                    }
                                }
                                if (!showSettings && !detailShowing) {
                                    FloatingGlassNavBar(
                                        selectedTab = selectedTab,
                                        onSelectTab = {
                                            showHistory = false
                                            selectedTab = it
                                        },
                                    )
                                }
                            }
                            if (musicActive && !hideMiniPlayerForLounge) MovingMiniPlayer(dock, playerState, cover)
                        }
                    }

                    if (floatingVideo) {
                        FloatingYouTubeVideo(
                            state = playerState,
                            onExpand = { nowPlayingExpanded = true },
                            onTogglePlay = { graph.player.togglePlayPause() },
                            onClose = {
                                graph.player.dismissVideo()
                                graph.ytFeed.onWatchSheetClosed()
                            },
                        ) {
                            PipVideoSurface(controller = graph.player.controller)
                        }
                    }

                    // Release the watch surface as soon as the floating window takes over.
                    AnimatedVisibility(
                        visible = sheetShowing,
                        enter = if (youtubeMode) slideInVertically(tween(340, easing = appleSheetEasing)) { it }
                            else slideInVertically(spring(dampingRatio = 1f, stiffness = if (lowPower) 480f else 235f)) { it },
                        exit = ExitTransition.None,
                    ) {
                        val liveState by graph.player.state.collectAsState()
                        if (youtubeMode) {
                            YouTubeWatchSheet(
                                graph = graph,
                                state = liveState,
                                shown = sheetShowing,
                                onCollapse = { nowPlayingExpanded = false },
                                onSelectRelated = { rel, relList ->
                                    graph.player.playTrack(rel.toMooziacTrack(), relList.map { it.toMooziacTrack() }, videoMode = true)
                                },
                                onTogglePlay = { graph.player.togglePlayPause() },
                                onSeekTo = { graph.player.seekTo(it) },
                                onNext = { graph.player.skipNext() },
                                onToggleLike = { graph.player.toggleLikeCurrent() },
                                onSetQuality = { graph.player.setVideoQuality(it) },
                                onToggleAudioOnly = { graph.player.toggleVideoMode() },
                                onSetSpeed = { graph.player.setSpeed(it) },
                                onEnterPip = { enterVideoPip() },
                            )
                        } else {
                            NowPlayingSheet(
                                graph = graph,
                                previewCover = cover.takeIf { playerState.currentTrack?.id == liveState.currentTrack?.id },
                                progressStyle = themeSettings.progressStyle,
                                progressVisibility = themeSettings.progressVisibility,
                                state = liveState,
                                shown = sheetShowing,
                                onCollapse = { nowPlayingExpanded = false },
                                onTogglePlay = { graph.player.togglePlayPause() },
                                onSeekTo = { graph.player.seekTo(it) },
                                onNext = { graph.player.skipNext() },
                                onPrev = { graph.player.skipPrevious() },
                                onToggleLike = { graph.player.toggleLikeCurrent() },
                                menuVisible = playerMenu != null,
                                onOpenMenu = { playerMenu = it },
                                onOpenFullJam = {
                                    app.mooziac.ui.screens.openDetail = null
                                    nowPlayingExpanded = false
                                    showSettings = false
                                    selectedTab = MooziacTab.JAM
                                },
                                onToggleRadio = { graph.player.toggleRadio() },
                            )
                        }
                    }

                    // Only one visible music surface owns reactions. The Lounge draws its own
                    // bursts at listener positions, including when there is no song yet.
                    if (musicActive && !showSettings && playerMenu == null &&
                        (sheetShowing || selectedTab != MooziacTab.JAM && (hasMiniPlayer || dockVisible))) {
                        app.mooziac.ui.screens.PlayerReactions(
                            graph, Modifier.align(if (sheetShowing) Alignment.Center else Alignment.BottomCenter)
                                .fillMaxWidth().navigationBarsPadding()
                                .padding(bottom = if (sheetShowing) 0.dp else 136.dp)
                                .height(if (sheetShowing) 240.dp else 166.dp),
                        )
                    }

                    val pendingJoin = if (jamRoom.isHost) jamRoom.pendingRequests.firstOrNull() else null
                    AnimatedVisibility(
                        visible = pendingJoin != null,
                        enter = slideInVertically { -it } + fadeIn(),
                        exit = slideOutVertically { -it } + fadeOut(),
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .statusBarsPadding()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                    ) {
                        pendingJoin?.let { req ->
                            Surface(
                                shape = RoundedCornerShape(18.dp),
                                color = tokens.dialogSurface,
                                tonalElevation = 8.dp,
                                shadowElevation = 10.dp,
                                border = BorderStroke(1.dp, tokens.glassBorder),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(34.dp)
                                            .clip(CircleShape)
                                            .background(tokens.accent.copy(alpha = 0.18f)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = req.displayName.take(1).uppercase(),
                                            color = tokens.accent,
                                            fontWeight = FontWeight.Bold,
                                        )
                                    }
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            text = "${req.displayName} wants to join",
                                            color = tokens.textPrimary,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        val extra = jamRoom.pendingRequests.size - 1
                                        Text(
                                            text = if (extra > 0) "Lounge ${jamRoom.code} · +$extra more waiting" else "Lounge ${jamRoom.code}",
                                            color = tokens.textSecondary,
                                            fontSize = 12.sp,
                                        )
                                    }
                                    TextButton(onClick = { graph.jamClient.denyGuest(req.clientId) }) {
                                        Text("Reject", color = MaterialTheme.colorScheme.error)
                                    }
                                    Button(
                                        onClick = { graph.jamClient.approveGuest(req.clientId) },
                                        colors = ButtonDefaults.buttonColors(
                                            containerColor = tokens.accent,
                                            contentColor = tokens.onAccent,
                                        ),
                                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text("Accept")
                                    }
                                }
                            }
                        }
                    }

                    playerMenu?.let { menu ->
                        val downloadJobs by graph.ytDlp.jobs.collectAsState()
                        PlayerOptionsSheet(
                            graph = graph,
                            state = playerState,
                            menu = menu,
                            onOpenMenu = { playerMenu = it },
                            onOpenArtist = { artist ->
                                playerMenu = null
                                nowPlayingExpanded = false
                                app.mooziac.ui.screens.openDetail = artist
                            },
                            onDismiss = { playerMenu = null },
                            playbackPrefs = playbackPrefs,
                            activeDownload = downloadJobs.firstOrNull { it.trackId == playerState.currentTrack?.id },
                            onDownloadTrack = {
                                playerState.currentTrack?.let { track ->
                                    graph.ytDlp.enqueueTrack(track)
                                    val status = if (graph.media.canDownload()) "Download queued" else "Connect to Wi-Fi to download"
                                    Toast.makeText(this@MainActivity, status, Toast.LENGTH_SHORT).show()
                                }
                            },
                            onOpenJam = {
                                app.mooziac.ui.screens.openDetail = null
                                nowPlayingExpanded = false
                                showSettings = false
                                selectedTab = MooziacTab.JAM
                            },
                        )
                    }
                }

                val inviteJam = rememberJamActions(graph) {
                    showSettings = false
                    nowPlayingExpanded = false
                    selectedTab = MooziacTab.JAM
                }
                jamCodePrompt?.let { code ->
                    AlertDialog(
                        onDismissRequest = { pendingJamCode.value = null },
                        containerColor = tokens.dialogSurface,
                        titleContentColor = tokens.textPrimary,
                        textContentColor = tokens.textSecondary,
                        title = { Text("Join a Lounge") },
                        text = { Text("Join Lounge $code and sync playback?") },
                        confirmButton = {
                            TextButton(onClick = {
                                pendingJamCode.value = null
                                inviteJam.join(code)
                            }) { Text("Join", color = tokens.accent) }
                        },
                        dismissButton = {
                            TextButton(onClick = { pendingJamCode.value = null }) { Text("Cancel", color = tokens.textSecondary) }
                        },
                    )
                }

                AppUpdateDialog(graph = graph)
                if (showReplay26) {
                    val fbStats = app.mooziac.ui.replay.ReplayCacheManager.flashbackStats.collectAsState().value
                    if (fbStats != null && fbStats.totalPlays > 0) {
                        app.mooziac.flashback.FlashbackOverlayScreen(
                            stats = fbStats,
                            onClose = { showReplay26 = false },
                        )
                    } else {
                        showReplay26 = false
                    }
                }
                app.mooziac.ui.onboarding.WelcomeTourHost(graph) { page ->
                    settingsStart = page
                    showSettings = true
                }
            }
        }
    }

    // While casting, the phone's volume keys control the computer (when the app is on screen).
    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent): Boolean {
        val step = when (keyCode) {
            android.view.KeyEvent.KEYCODE_VOLUME_UP -> 0.0625f
            android.view.KeyEvent.KEYCODE_VOLUME_DOWN -> -0.0625f
            else -> 0f
        }
        if (step != 0f && (application as MooziacApp).graph.player.casting.value) {
            val client = app.mooziac.core.connect.MooziacConnectClient
            client.sendCommand("volume", value = (client.state.value.volume + step).coerceIn(0f, 1f).toDouble())
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLaunchIntent(intent)
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        isInPip.value = isInPictureInPictureMode
        val graph = (application as MooziacApp).graph
        if (!isInPictureInPictureMode && !lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
            if (!graph.prefs.backgroundPlaybackCache) {
                graph.player.controller?.pause()
                graph.player.controller?.stop()
                stopService(Intent(this, app.mooziac.core.playback.MooziacPlaybackService::class.java))
                finishAndRemoveTask()
            }
        }
    }

    override fun onStart() {
        super.onStart()
        (application as MooziacApp).graph.onForeground()
    }

    override fun onStop() {
        super.onStop()
        val graph = (application as MooziacApp).graph
        val inPip = isInPictureInPictureMode || isInPip.value
        if (!isChangingConfigurations && !inPip && !graph.prefs.backgroundPlaybackCache) {
            graph.player.controller?.pause()
        }
    }

    override fun onDestroy() {
        val graph = (application as MooziacApp).graph
        if (isFinishing) graph.ytDlp.permissionGate = null
        if (isFinishing && !graph.prefs.backgroundPlaybackCache) {
            graph.player.controller?.pause()
            graph.player.controller?.stop()
            stopService(Intent(this, app.mooziac.core.playback.MooziacPlaybackService::class.java))
        }
        super.onDestroy()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        val graph = (application as MooziacApp).graph
        val state = graph.player.state.value
        if (graph.player.youtubeMode.value && graph.prefs.backgroundPlaybackCache && state.isVideoMode && state.isPlaying) {
            enterVideoPip()
        }
    }

    private fun enterVideoPip() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val builder = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setSeamlessResizeEnabled(true)
            }
            enterPictureInPictureMode(builder.build())
        }
    }

    private fun handleLaunchIntent(intent: Intent?) {
        if (intent?.action == REVIEW_UPDATE) {
            intent.action = null
            (application as MooziacApp).graph.updater.reviewDownloadedUpdate()
            return
        }
        if (intent?.action == app.mooziac.core.jam.REVIEW_LOUNGE) {
            reviewLounge.value = true
            intent.action = null
            return
        }
        val data = intent?.data ?: return
        val code = when {
            data.scheme == "mooziac" && data.host == "jam" -> data.lastPathSegment
            data.host == "mooziac.pages.dev" && data.pathSegments.firstOrNull() == "jam" -> data.pathSegments.getOrNull(1)
            else -> null
        }?.trim()?.uppercase()
        if (!code.isNullOrBlank()) {
            pendingJamCode.value = code
        }
    }
}

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@androidx.compose.runtime.Composable
private fun PipVideoSurface(controller: androidx.media3.session.MediaController?) {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black),
    ) {
        if (controller != null) {
            AndroidView(
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        useController = false
                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                        player = controller
                    }
                },
                update = { it.player = controller },
                onRelease = { it.player = null },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}
