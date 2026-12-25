package app.mooziac.ui.screens

import android.content.Context
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.FilterChip
import androidx.compose.material3.IconButton
import app.mooziac.core.youtube.findMusicVideos
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.res.stringResource
import app.mooziac.R
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.download.DownloadState
import app.mooziac.ui.voice.VoiceSearchButton
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.pages.MoodAndGenres
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppTextFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.liquidGlass
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.saveable.rememberSaveable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class SearchViewStage { EMPTY, RESULTS }

@Volatile
private var cachedMoodGroups: List<MoodAndGenres>? = null

@Volatile
private var cachedMoodLocaleKey: String = ""

private val FALLBACK_MOOD_PALETTE = listOf(
    Color(0xFFB64572),
    Color(0xFF9E4CE0),
    Color(0xFF3E7FE0),
    Color(0xFF289C8E),
    Color(0xFFD96D34),
    Color(0xFF47B374),
    Color(0xFF6F5CE0),
    Color(0xFFE04869),
)

private fun moodAccentColor(item: MoodAndGenres.Item, index: Int): Color {
    val raw = item.stripeColor
    if (raw != null && raw != 0L) {
        val c = Color(raw.toInt() or 0xFF000000.toInt())
        if (c.red + c.green + c.blue > 0.35f) return c
    }
    return FALLBACK_MOOD_PALETTE[index % FALLBACK_MOOD_PALETTE.size]
}

private val APPLE_SEARCH_EASE = CubicBezierEasing(0.32f, 0.72f, 0f, 1f)

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun SearchScreen(
    graph: AppGraph,
    bottomInsetPadding: Dp,
    active: Boolean,
    openSettings: (SettingsPage) -> Unit,
    openPlaylist: (Long) -> Unit,
    onOpenVideoInForYou: (MooziacTrack) -> Unit = {},
) {
    val tokens = LocalMooziacTokens.current
    val backdrop = LocalLayerBackdrop.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focusRequester = remember { FocusRequester() }
    val haptics = rememberMooziacHaptics()
    val downloadJobs by graph.ytDlp.jobs.collectAsState()

    var query by rememberSaveable { mutableStateOf("") }
    var isFocused by remember { mutableStateOf(false) }
    var submitted by rememberSaveable { mutableStateOf<String?>(null) }
    val clean = query.trim()
    val library = libraryMatches(graph, clean, active)
    val settings = remember(clean, context) { if (clean.length >= 2) matchingPages(clean, context) else emptyList() }
    var showAllLocal by remember(clean) { mutableStateOf(false) }
    var sections by remember(clean) { mutableStateOf<List<SearchSection>?>(null) }
    var categoryFilter by remember(clean) { mutableStateOf<SearchCategory?>(null) }
    var suggestions by remember(clean) { mutableStateOf<List<String>>(emptyList()) }
    val localeKey = remember { java.util.Locale.getDefault().toLanguageTag() }
    var moodGroups by remember {
        mutableStateOf(if (cachedMoodLocaleKey == localeKey) cachedMoodGroups.orEmpty() else emptyList())
    }
    var moodsLoading by remember { mutableStateOf(moodGroups.isEmpty()) }

    LaunchedEffect(localeKey) {
        if (cachedMoodLocaleKey == localeKey && !cachedMoodGroups.isNullOrEmpty()) {
            moodGroups = cachedMoodGroups.orEmpty()
            moodsLoading = false
            return@LaunchedEffect
        }
        moodsLoading = true
        val fetched = withContext(Dispatchers.IO) {
            YouTube.moodAndGenres().getOrNull().orEmpty()
        }
        if (fetched.isNotEmpty()) {
            cachedMoodGroups = fetched
            cachedMoodLocaleKey = localeKey
            moodGroups = fetched
        }
        moodsLoading = false
    }

    LaunchedEffect(clean, submitted) {
        if (clean.isBlank() || sections != null) return@LaunchedEffect
        if (clean != submitted) delay(400)
        sections = searchSections(clean)
    }
    val missingVideos = sections?.let { rows ->
        rows.isNotEmpty() && rows.none { it.category == SearchCategory.VIDEOS }
    } == true
    LaunchedEffect(clean, missingVideos) {
        if (missingVideos) {
            val videos = withContext(Dispatchers.IO) { findMusicVideos(clean) }
            sections = sections?.let { addVideoShelf(it, videos) }
        }
    }
    LaunchedEffect(clean, submitted) {
        if (clean.length < 2 || clean == submitted) return@LaunchedEffect
        delay(300)
        suggestions = withContext(Dispatchers.IO) {
            YouTube.searchSuggestions(clean).getOrNull()?.queries.orEmpty().distinct().take(3)
        }
    }

    fun loadMore(section: SearchSection) {
        val filter = section.category.ytFilter ?: return
        if (section.loading) return
        fun replace(next: SearchSection) {
            sections = sections?.map { if (it.category == section.category) next else it }
        }
        replace(section.copy(loading = true))
        scope.launch {
            val page = withContext(Dispatchers.IO) {
                val token = section.continuation
                if (token == null) YouTube.search(clean, filter).getOrNull()
                else YouTube.searchContinuation(token).getOrNull()
            }
            if (page == null) {
                replace(section)
            } else {
                replace(section.copy(
                    rows = (section.rows + page.items).distinctBy { it.id },
                    continuation = page.continuation,
                    canExpand = page.continuation != null && page.continuation != section.continuation,
                ))
            }
        }
    }

    val historyPrefs = remember { context.getSharedPreferences("search_history", Context.MODE_PRIVATE) }
    var history by remember {
        mutableStateOf(historyPrefs.getString("q", "").orEmpty().split('\n').filter { it.isNotBlank() })
    }

    fun saveHistory(list: List<String>) {
        history = list
        historyPrefs.edit().putString("q", list.joinToString("\n")).apply()
    }

    fun executeSearch(q: String = query) {
        val term = q.trim()
        if (term.isEmpty()) return
        saveHistory((listOf(term) + history.filter { it != term }).take(8))
        query = term
        submitted = term
        focusManager.clearFocus()
        keyboard?.hide()
    }

    val searchScale by animateFloatAsState(
        targetValue = if (isFocused) 1.015f else 1f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = 420f),
        label = "searchScale",
    )
    val searchBorder by animateColorAsState(
        targetValue = if (isFocused) tokens.accent else tokens.glassBorder,
        animationSpec = tween(220),
        label = "searchBorder",
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(horizontal = 20.dp),
    ) {
        Spacer(Modifier.height(12.dp))
        Text(
            text = stringResource(R.string.nav_search),
            color = tokens.textPrimary,
            fontFamily = AppDisplayFontFamily,
            fontSize = 34.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = (-0.6).sp,
        )
        Spacer(Modifier.height(12.dp))

        // Liquid Glass Apple Music Search Bar + Animated Cancel Pill
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(48.dp)
                    .graphicsLayer {
                        scaleX = searchScale
                        scaleY = searchScale
                    }
                    .liquidGlass(backdrop = backdrop, shape = CircleShape, interactive = true, pressedScale = 1.01f, elevation = 4.dp)
                    .border(1.2.dp, searchBorder, CircleShape)
                    .padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    imageVector = Icons.Rounded.Search,
                    contentDescription = stringResource(R.string.nav_search),
                    tint = if (isFocused) tokens.accent else tokens.textSecondary,
                    modifier = Modifier.size(20.dp),
                )
                Box(
                    modifier = Modifier.weight(1f),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (query.isEmpty()) {
                        Text(
                            text = stringResource(R.string.search_placeholder),
                            color = tokens.textTertiary,
                            fontSize = 15.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = { query = it; submitted = null },
                        singleLine = true,
                        textStyle = TextStyle(
                            fontFamily = AppTextFontFamily,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium,
                            color = tokens.textPrimary,
                        ),
                        cursorBrush = SolidColor(tokens.accent),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { haptics.confirm(); executeSearch() }),
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(focusRequester)
                            .onFocusChanged { isFocused = it.isFocused },
                    )
                }

                VoiceSearchButton(
                    tint = tokens.textSecondary,
                    onPartial = { query = it; submitted = null },
                    onResult = {
                        query = it
                        executeSearch(it)
                    },
                )

                AnimatedVisibility(
                    visible = query.isNotEmpty(),
                    enter = fadeIn(tween(150)) + scaleIn(tween(150)),
                    exit = fadeOut(tween(120)) + scaleOut(tween(120)),
                ) {
                    Box(
                        modifier = Modifier
                            .size(24.dp)
                            .clip(CircleShape)
                            .background(tokens.glassStrongFill)
                            .clickable {
                                query = ""
                                submitted = null
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.clear), tint = tokens.textSecondary, modifier = Modifier.size(14.dp))
                    }
                }
            }

            AnimatedVisibility(
                visible = isFocused || query.isNotEmpty(),
                enter = fadeIn(tween(200)) + expandHorizontally(),
                exit = fadeOut(tween(160)) + shrinkHorizontally(),
            ) {
                Box(
                    modifier = Modifier
                        .padding(start = 10.dp)
                        .height(40.dp)
                        .liquidGlass(backdrop = backdrop, shape = CircleShape, interactive = true, pressedScale = 0.96f, elevation = 2.dp)
                        .clickable {
                            query = ""
                            submitted = null
                            focusManager.clearFocus()
                            keyboard?.hide()
                        }
                        .padding(horizontal = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(R.string.cancel),
                        color = tokens.accent,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }

        Spacer(Modifier.height(12.dp))

        val stage = when {
            clean.isEmpty() -> SearchViewStage.EMPTY
            else -> SearchViewStage.RESULTS
        }

        AnimatedContent(
            targetState = stage,
            transitionSpec = {
                (fadeIn(tween(240, easing = APPLE_SEARCH_EASE)) +
                    slideInVertically(tween(260, easing = APPLE_SEARCH_EASE)) { it / 22 }) togetherWith
                    fadeOut(tween(150))
            },
            label = "searchStage",
        ) { activeStage ->
            when (activeStage) {
                SearchViewStage.EMPTY -> {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(2),
                        contentPadding = PaddingValues(bottom = bottomInsetPadding),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        if (history.isNotEmpty()) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = stringResource(R.string.recent_searches),
                                        color = tokens.textPrimary,
                                        fontFamily = AppDisplayFontFamily,
                                        fontSize = 17.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(tokens.fieldFill)
                                            .clickable { saveHistory(emptyList()) }
                                            .padding(horizontal = 10.dp, vertical = 4.dp),
                                    ) {
                                        Text(stringResource(R.string.clear), color = tokens.accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                            items(history.size, span = { GridItemSpan(maxLineSpan) }) { i ->
                                val past = history[i]
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(tokens.fieldFill)
                                        .clickable {
                                            query = past
                                            executeSearch(past)
                                        }
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Icon(Icons.Rounded.History, contentDescription = null, tint = tokens.textTertiary, modifier = Modifier.size(18.dp))
                                    Text(past, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Box(
                                        modifier = Modifier
                                            .size(24.dp)
                                            .clip(CircleShape)
                                            .background(tokens.glassStrongFill)
                                            .clickable { saveHistory(history - past) },
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(Icons.Rounded.Close, contentDescription = "Remove", tint = tokens.textSecondary, modifier = Modifier.size(13.dp))
                                    }
                                }
                            }
                        }

                        if (moodsLoading && moodGroups.isEmpty()) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Text(
                                    text = "Moods & Genres",
                                    color = tokens.textPrimary,
                                    fontFamily = AppDisplayFontFamily,
                                    fontSize = 19.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier.padding(top = 4.dp),
                                )
                            }
                            items(8, key = { i -> "mood_skel_$i" }) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(104.dp)
                                        .clip(RoundedCornerShape(18.dp))
                                        .background(tokens.glassFill)
                                        .border(0.75.dp, Color.White.copy(alpha = 0.08f), RoundedCornerShape(18.dp)),
                                )
                            }
                        } else {
                            moodGroups.forEachIndexed { gIdx, group ->
                                item(key = "mood_hdr_$gIdx", span = { GridItemSpan(maxLineSpan) }) {
                                    Text(
                                        text = group.title,
                                        color = tokens.textPrimary,
                                        fontFamily = AppDisplayFontFamily,
                                        fontSize = 19.sp,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier.padding(top = if (gIdx == 0) 4.dp else 10.dp),
                                    )
                                }
                                items(
                                    count = group.items.size,
                                    key = { i -> "mood_${gIdx}_$i" },
                                    span = { i ->
                                        if (group.items.size % 2 == 1 && i == group.items.lastIndex) {
                                            GridItemSpan(maxLineSpan)
                                        } else {
                                            GridItemSpan(1)
                                        }
                                    },
                                ) { i ->
                                    val moodItem = group.items[i]
                                    val accent = remember(moodItem.stripeColor, gIdx, i) {
                                        moodAccentColor(moodItem, gIdx * 7 + i)
                                    }
                                    val browseItem = remember(moodItem) {
                                        BrowseItem(
                                            title = moodItem.title,
                                            browseEndpoint = moodItem.endpoint,
                                            thumbnail = moodItem.thumbnail,
                                            accentColor = moodItem.stripeColor,
                                        )
                                    }
                                    val coverUrl = rememberMoodArtwork(graph.musicExplore, browseItem)
                                    val inter = remember { MutableInteractionSource() }
                                    val pressed by inter.collectIsPressedAsState()
                                    val scale by animateFloatAsState(
                                        targetValue = if (pressed) 0.96f else 1f,
                                        animationSpec = spring(dampingRatio = 0.72f, stiffness = 480f),
                                        label = "moodScale",
                                    )
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .height(104.dp)
                                            .graphicsLayer { scaleX = scale; scaleY = scale }
                                            .clip(RoundedCornerShape(18.dp))
                                            .background(
                                                Brush.linearGradient(
                                                    colors = listOf(
                                                        accent.copy(alpha = 0.72f),
                                                        accent.copy(alpha = 0.28f),
                                                    ),
                                                ),
                                            )
                                            .border(0.6.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(18.dp))
                                            .clickable(interactionSource = inter, indication = null) {
                                                haptics.click()
                                                openMood = Mood(
                                                    moodItem.title,
                                                    moodItem.endpoint.browseId,
                                                    moodItem.endpoint.params,
                                                )
                                            },
                                    ) {
                                        if (!coverUrl.isNullOrBlank()) {
                                            AsyncImage(
                                                model = coverUrl,
                                                contentDescription = moodItem.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        }
                                        // Soft Apple Music-style bottom vignette so white text pops over any artwork
                                        Box(
                                            Modifier
                                                .fillMaxSize()
                                                .background(
                                                    Brush.verticalGradient(
                                                        0f to Color.Transparent,
                                                        0.45f to Color.Black.copy(alpha = 0.18f),
                                                        1f to Color.Black.copy(alpha = 0.78f),
                                                    ),
                                                ),
                                        )
                                        Text(
                                            text = moodItem.title,
                                            color = Color.White,
                                            fontFamily = AppDisplayFontFamily,
                                            fontSize = 16.5.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                            lineHeight = 19.sp,
                                            modifier = Modifier
                                                .align(Alignment.BottomStart)
                                                .padding(horizontal = 13.dp, vertical = 11.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                SearchViewStage.RESULTS -> {
                    val categories = sections.orEmpty().map { it.category }
                    val results = sections.orEmpty().filter { categoryFilter == null || it.category == categoryFilter }
                    LazyColumn(
                        contentPadding = PaddingValues(bottom = bottomInsetPadding),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (isFocused && submitted != clean && suggestions.isNotEmpty()) {
                            item {
                                Text(
                                    text = "Suggestions",
                                    color = tokens.textSecondary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.padding(top = 6.dp, bottom = 2.dp),
                                )
                            }
                            items(suggestions, key = { sug -> sug }) { sug ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(tokens.fieldFill)
                                        .clickable {
                                            query = sug
                                            executeSearch(sug)
                                        }
                                        .padding(vertical = 11.dp, horizontal = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Icon(Icons.Rounded.Search, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                                    Text(sug, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }

                        if (categories.size > 1) item(key = "search-filters") {
                            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                for (category in listOf(null) + SearchCategory.entries.filter { it in categories }) {
                                    FilterChip(
                                        selected = categoryFilter == category,
                                        onClick = { categoryFilter = category },
                                        label = { Text(category?.label ?: "All") },
                                    )
                                }
                            }
                        }
                        if (categoryFilter == null && settings.isNotEmpty()) {
                            items(settings, key = { "settings-${it.first.name}" }) { (page, matches) ->
                                SettingsRow(Icons.Rounded.Settings, page.title, matches?.ifBlank { null } ?: "Settings",
                                    onClick = { focusManager.clearFocus(); openSettings(page) }) {
                                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textSecondary)
                                }
                            }
                        }
                        if (categoryFilter == null && (library.lists.isNotEmpty() || library.songs.isNotEmpty())) {
                            item { Text("Your library", color = tokens.textPrimary, fontSize = 19.sp,
                                fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp)) }
                            items(if (showAllLocal) library.lists else library.lists.take(2), key = { "playlist-${it.id}" }) { list ->
                                SettingsRow(Icons.AutoMirrored.Rounded.QueueMusic, list.name, "${list.trackCount} tracks",
                                    onClick = { focusManager.clearFocus(); openPlaylist(list.id) }) {
                                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textSecondary)
                                }
                            }
                            items(if (showAllLocal) library.songs else library.songs.take(4), key = { "local-${it.id}" }) { track ->
                                SearchSongRow(track, null, onPlay = {
                                    focusManager.clearFocus()
                                    keyboard?.hide()
                                    graph.player.playTrack(track, library.songs)
                                }, onLongClick = { menuSong = track }, onDownload = null)
                            }
                            if (library.songs.size > 4 || library.lists.size > 2) item {
                                androidx.compose.material3.TextButton(onClick = { showAllLocal = !showAllLocal }) {
                                    Text(if (showAllLocal) "Show less" else "More from your library")
                                }
                            }
                        }
                        if (sections == null) item {
                            Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(Modifier.size(22.dp), color = tokens.accent, strokeWidth = 2.dp)
                            }
                        } else if (results.isEmpty() && library.songs.isEmpty() && library.lists.isEmpty() && settings.isEmpty()) item {
                            Text("No results found", color = tokens.textSecondary, modifier = Modifier.padding(16.dp))
                        }
                        val allVideos = sections.orEmpty()
                            .filter { it.category == SearchCategory.VIDEOS }
                            .flatMap { it.rows }
                            .filterIsInstance<SongItem>()
                        val songVideoMatches = if (categoryFilter != null) emptyMap<String, SongItem>()
                        else sections.orEmpty()
                            .filter { it.category == SearchCategory.SONGS }
                            .flatMap { it.rows }
                            .filterIsInstance<SongItem>()
                            .mapNotNull { song -> matchVideoForSong(song, allVideos)?.let { song.id to it } }
                            .toMap()
                        val matchedVideoIds = songVideoMatches.values.map { it.id }.toSet()
                        results.forEach { section ->
                            val category = section.category
                            val visibleRows = if (categoryFilter == null && category == SearchCategory.VIDEOS) {
                                section.rows.filterNot { it.id in matchedVideoIds }
                            } else {
                                section.rows
                            }
                            if (visibleRows.isEmpty()) return@forEach
                            item(key = category.name) {
                                Text(category.label, color = tokens.textPrimary, fontSize = 19.sp,
                                    fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
                            }
                            items(visibleRows, key = { "${category.name}_${it.id}" }) { ytItem ->
                                when (ytItem) {
                                    is SongItem -> {
                                        val track = remember(ytItem.id) { ytItem.toMooziacTrack() }
                                        val matchedVideo = songVideoMatches[ytItem.id]
                                        val watchTrack = remember(ytItem.id, matchedVideo?.id) {
                                            matchedVideo?.toMooziacTrack() ?: track.takeIf { category == SearchCategory.VIDEOS }
                                        }
                                        SearchSongRow(
                                            track = track,
                                            video = category == SearchCategory.VIDEOS,
                                            dlJob = downloadJobs.firstOrNull { it.trackId == track.id },
                                            onPlay = {
                                                focusManager.clearFocus()
                                                keyboard?.hide()
                                                graph.player.playTrackWithRadio(track)
                                            },
                                            onLongClick = { menuSong = track },
                                            onDownload = null,
                                            onWatchVideo = watchTrack?.let { vt ->
                                                {
                                                    focusManager.clearFocus()
                                                    keyboard?.hide()
                                                    onOpenVideoInForYou(vt)
                                                }
                                            },
                                        )
                                    }
                                    is AlbumItem -> {
                                        SearchCollectionRow(
                                            title = ytItem.title,
                                            subtitle = ytItem.artists?.joinToString(", ") { it.name }.orEmpty().ifBlank { "Album" },
                                            artworkUrl = ArtworkUrl.highRes(ytItem.thumbnail, ytItem.id, 400),
                                            isCircular = false,
                                            onClick = { openDetail = ytItem.albumDetail() },
                                        )
                                    }
                                    is ArtistItem -> {
                                        SearchCollectionRow(
                                            title = ytItem.title,
                                            subtitle = "Artist",
                                            artworkUrl = ArtworkUrl.highRes(ytItem.thumbnail, ytItem.id, 400),
                                            isCircular = true,
                                            onClick = { openDetail = Detail(ytItem.title, ytItem.id, isAlbum = false, isArtist = true, artworkUrl = ytItem.thumbnail) },
                                        )
                                    }
                                    is PlaylistItem -> {
                                        SearchCollectionRow(
                                            title = ytItem.title,
                                            subtitle = ytItem.author?.name.orEmpty().ifBlank { "Playlist" },
                                            artworkUrl = ArtworkUrl.highRes(ytItem.thumbnail, ytItem.id, 400),
                                            isCircular = false,
                                            onClick = { openDetail = Detail(ytItem.title, ytItem.id, isAlbum = false, artworkUrl = ytItem.thumbnail) },
                                        )
                                    }
                                    is BrowseItem -> {
                                        SearchCollectionRow(
                                            title = ytItem.title,
                                            subtitle = "Explore",
                                            artworkUrl = ArtworkUrl.highRes(ytItem.thumbnail, ytItem.id, 400),
                                            isCircular = false,
                                            onClick = {
                                                openMood = Mood(ytItem.title, ytItem.browseEndpoint.browseId, ytItem.browseEndpoint.params)
                                            },
                                        )
                                    }
                                }
                            }

                            if (section.canExpand) item {
                                androidx.compose.material3.TextButton(
                                    enabled = !section.loading, onClick = { loadMore(section) },
                                ) {
                                    Text(if (section.loading) "Loading…" else "More ${category.label.lowercase()}")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SearchSongRow(
    track: MooziacTrack,
    dlJob: app.mooziac.core.download.DownloadJob?,
    onPlay: () -> Unit,
    onLongClick: () -> Unit,
    onDownload: (() -> Unit)?,
    onWatchVideo: (() -> Unit)? = null,
    video: Boolean = false,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    Column(Modifier.fillMaxWidth()) {
      Row(
        modifier = Modifier.fillMaxWidth()
            .combinedClickable(
                onLongClick = { haptics.longPress(); onLongClick() },
                onClick = { haptics.click(); onPlay() },
            )
            .padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
      ) {
        Box(
            modifier = Modifier.width(if (video) 92.dp else 52.dp).height(52.dp).clip(RoundedCornerShape(12.dp)),
        ) {
            AsyncImage(
                model = if (video) "https://i.ytimg.com/vi/${track.id}/hqdefault.jpg"
                    else ArtworkUrl.highRes(track.artworkUrl, track.id, 400),
                contentDescription = track.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
            if (track.durationSec > 0) {
                val m = track.durationSec / 60
                val s = track.durationSec % 60
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(3.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Color.Black.copy(alpha = 0.76f))
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                ) {
                    Text(
                        text = "%d:%02d".format(m, s),
                        color = Color.White,
                        fontSize = 9.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(track.title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(track.artist, color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (onWatchVideo != null) {
            IconButton(onClick = { haptics.click(); onWatchVideo() }) {
                Icon(
                    Icons.Rounded.Videocam,
                    contentDescription = "Watch music video in For You",
                    tint = tokens.accent,
                    modifier = Modifier.size(22.dp),
                )
            }
        } else if (onDownload != null) IconButton(onClick = onDownload) {
            when (dlJob?.state) {
                DownloadState.QUEUED, DownloadState.RUNNING -> {
                    DownloadIndicator(dlJob.transferPercent)
                }
                DownloadState.DONE -> {
                    Icon(
                        Icons.Rounded.DownloadDone,
                        contentDescription = "Downloaded",
                        tint = if (tokens.isLightSurface) Color(0xFF1F9D38) else Color(0xFF34C759),
                        modifier = Modifier.size(22.dp),
                    )
                }
                else -> {
                    Icon(Icons.Rounded.Download, contentDescription = "Download", tint = tokens.controlTint, modifier = Modifier.size(22.dp))
                }
            }
        }
        Icon(Icons.Rounded.PlayCircle, contentDescription = "Play", tint = tokens.accent, modifier = Modifier.size(28.dp))
      }
      FadedTrackDivider(Modifier.padding(start = if (video) 114.dp else 74.dp))
    }
}

@Composable
private fun SearchCollectionRow(
    title: String,
    subtitle: String,
    artworkUrl: String,
    isCircular: Boolean,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val shape = if (isCircular) CircleShape else RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .liquidGlass(backdrop = null, shape = RoundedCornerShape(18.dp), elevation = 0.dp)
            .clickable { haptics.click(); onClick() }
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        AsyncImage(
            model = artworkUrl,
            contentDescription = title,
            contentScale = ContentScale.Crop,
            modifier = Modifier.size(54.dp).clip(shape),
        )
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = tokens.textTertiary)
    }
}
