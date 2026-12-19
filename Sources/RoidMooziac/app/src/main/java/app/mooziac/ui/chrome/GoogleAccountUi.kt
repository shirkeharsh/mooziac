package app.mooziac.ui.chrome

import android.annotation.SuppressLint
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import app.mooziac.AppGraph
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.liquidGlass

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun GoogleSignInDialog(
    onCaptured: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        title = {
            Text(
                "Sign in with Google",
                fontFamily = AppDisplayFontFamily,
                fontWeight = FontWeight.Bold,
            )
        },
        text = {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(420.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.White),
            ) {
                AndroidView(
                    factory = { ctx ->
                        WebView(ctx).apply {
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            webViewClient = object : WebViewClient() {
                                override fun onPageFinished(view: WebView?, url: String?) {
                                    val cookies = CookieManager.getInstance().getCookie("https://music.youtube.com").orEmpty()
                                    if (app.mooziac.innertube.YouTube.hasLoginCookie(cookies)) {
                                        onCaptured(cookies)
                                    }
                                }
                            }
                            loadUrl("https://accounts.google.com/ServiceLogin?continue=https://music.youtube.com/")
                        }
                    },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Close", color = tokens.accent)
            }
        },
    )
}

/**
 * Authentic rounded-rectangle YouTube play icon.
 */
@Composable
fun YouTubePlayLogo(
    widthDp: Int = 24,
    heightDp: Int = 17,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .size(width = widthDp.dp, height = heightDp.dp)
            .clip(RoundedCornerShape((heightDp * 0.28f).dp))
            .background(Color(0xFFFF0033)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = Icons.Rounded.PlayArrow,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier.size((heightDp * 0.78f).dp),
        )
    }
}

@Composable
fun YouTubeModeCapsule(
    graph: AppGraph,
    isYouTubeActive: Boolean,
    modifier: Modifier = Modifier,
) {
    val tokens = LocalMooziacTokens.current
    val backdrop = LocalLayerBackdrop.current

    Row(
        modifier = modifier
            .size(38.dp)
            .liquidGlass(
                backdrop = backdrop,
                shape = CircleShape,
                interactive = true,
                pressedScale = 1.05f,
                tintColor = if (isYouTubeActive) tokens.accent else null,
                tintAlpha = if (isYouTubeActive) 0.16f else null,
                elevation = 6.dp,
            )
            .clickable {
                if (!isYouTubeActive) {
                    graph.ytFeed.refreshHome()
                }
                graph.player.switchMode(!isYouTubeActive)
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        if (isYouTubeActive) {
            Icon(
                imageVector = Icons.Rounded.MusicNote,
                contentDescription = "Switch to Music",
                tint = tokens.accent,
                modifier = Modifier.size(20.dp),
            )
        } else {
            YouTubePlayLogo(
                widthDp = 22,
                heightDp = 15,
                modifier = Modifier.semantics { contentDescription = "Switch to YouTube" },
            )
        }
    }
}

@Composable
fun AccountAvatarIcon(
    graph: AppGraph,
    tint: Color,
    iconSize: androidx.compose.ui.unit.Dp = 21.dp,
    avatarSize: androidx.compose.ui.unit.Dp = 30.dp,
) {
    val syncState by graph.accountSync.state.collectAsState()
    val avatar = syncState.accountAvatarUrl?.takeIf { syncState.signedIn && it.isNotBlank() }
    if (avatar != null) {
        coil3.compose.AsyncImage(
            model = avatar,
            contentDescription = "Account and settings",
            contentScale = androidx.compose.ui.layout.ContentScale.Crop,
            modifier = Modifier
                .size(avatarSize)
                .clip(CircleShape),
        )
    } else {
        Icon(
            imageVector = Icons.Rounded.Person,
            contentDescription = "Account and settings",
            tint = tint,
            modifier = Modifier.size(iconSize),
        )
    }
}
