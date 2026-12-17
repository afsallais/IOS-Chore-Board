package com.afsallais.choreboard

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalDate
import java.time.format.DateTimeFormatter

/** The web board's colours: enamel-blue station sign, yellow lettering. */
class Palette(val wall: Color, val board: Color, val frame: Color, val paper: Color, val muted: Color, val accent: Color, val coral: Color, val go: Color)
private val Night = Palette(Color(0xFF061534), Color(0xFF0A2B6E), Color(0xFF1D4AA8), Color(0xFFF6F1DE), Color(0xFFA9BDE6), Color(0xFFFFC61E), Color(0xFFFF7A59), Color(0xFF5BE39A))
private val Daylight = Palette(Color(0xFFE9EFFB), Color.White, Color(0xFFC5D5F6), Color(0xFF0A1F4D), Color(0xFF4E5C87), Color(0xFF1D4AA8), Color(0xFFB93A17), Color(0xFF14793F))
private val LocalPalette = staticCompositionLocalOf { Night }

val Wall @Composable get() = LocalPalette.current.wall
val BoardBlue @Composable get() = LocalPalette.current.board
val Frame @Composable get() = LocalPalette.current.frame
val Paper @Composable get() = LocalPalette.current.paper
val Muted @Composable get() = LocalPalette.current.muted
val Hairline @Composable get() = LocalPalette.current.paper.copy(alpha = .18f)
/** Headings, links and your own name. */
val Accent @Composable get() = LocalPalette.current.accent
val Coral @Composable get() = LocalPalette.current.coral
val Go @Composable get() = LocalPalette.current.go
// Fills with dark lettering on them, the same in both themes.
val Signal = Color(0xFFFFC61E)
val CoralFill = Color(0xFFFF9A80)
val GoFill = Color(0xFF6FE3A5)
val Ink = Color(0xFF06173F)
val AvatarBlue = Color(0xFF1D4AA8)
val FlapLetter = Color(0xFFF6F1DE)

enum class Appearance(val label: String) { System("Match phone"), Light("Light"), Dark("Dark") }

val Sign = FontFamily(Font(R.font.barlow_condensed_bold, FontWeight.Bold))
fun sign(size: Int) = TextStyle(fontFamily = Sign, fontWeight = FontWeight.Bold, fontSize = size.sp)

val LocalDate.long: String get() = format(DateTimeFormatter.ofPattern("EEEE d MMMM"))
val LocalDate.short: String get() = format(DateTimeFormatter.ofPattern("EEE d MMM"))

@Composable
fun BoardTheme(dark: Boolean, content: @Composable () -> Unit) {
    val c = if (dark) Night else Daylight
    val onAccent = if (dark) Ink else Color.White
    val base = if (dark) darkColorScheme() else lightColorScheme()
    CompositionLocalProvider(LocalPalette provides c) {
        MaterialTheme(base.copy(primary = c.accent, onPrimary = onAccent, secondary = c.accent, onSecondary = onAccent,
            secondaryContainer = c.frame, onSecondaryContainer = c.paper, background = c.wall, onBackground = c.paper, surface = c.wall, onSurface = c.paper,
            surfaceVariant = c.board, onSurfaceVariant = c.muted, surfaceContainer = c.board, surfaceContainerLow = c.board,
            surfaceContainerHigh = c.board, surfaceContainerHighest = c.frame, outline = c.muted, outlineVariant = c.paper.copy(alpha = .18f), error = c.coral, onError = onAccent), content = content)
    }
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Box(modifier.fillMaxWidth().clip(shape).background(Frame).padding(3.dp)) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(13.dp)).background(BoardBlue).padding(15.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) { content() }
    }
}

@Composable
fun Heading(text: String, size: Int = 30, modifier: Modifier = Modifier) =
    Text(text, modifier.semantics { heading() }, color = Accent, style = sign(size))

@Composable
fun SignButton(text: String, modifier: Modifier = Modifier, tint: Color? = null, filled: Boolean = true, enabled: Boolean = true, onClick: () -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    val color = tint ?: if (filled) Signal else Accent
    val sized = modifier.heightIn(min = 48.dp)
    if (filled) Button(onClick, sized, enabled, shape, ButtonDefaults.buttonColors(containerColor = color, contentColor = Ink,
        disabledContainerColor = color.copy(alpha = .5f), disabledContentColor = Ink)) { Text(text, style = sign(20)) }
    else OutlinedButton(onClick, sized, enabled, shape, ButtonDefaults.outlinedButtonColors(contentColor = color),
        border = BorderStroke(2.dp, color.copy(alpha = if (enabled) 1f else .5f))) { Text(text, style = sign(20)) }
}

@Composable
fun Tag(text: String, color: Color = Signal) = Text(text,
    Modifier.clip(RoundedCornerShape(5.dp)).background(color).padding(horizontal = 10.dp, vertical = 3.dp), color = Ink, style = sign(19), maxLines = 1)

/** Names spelled out in split-flap tiles, one name per line, as large as the width allows. */
@Composable
fun FlapNames(names: List<String>) {
    BoxWithConstraints(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = names.joinToString(" and ") }) {
        val longest = names.maxOf { it.length }.coerceAtLeast(1)
        val width = ((maxWidth - 3.dp * (longest - 1)) / longest).coerceAtMost(44.dp)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            names.forEach { name ->
                key(name) {
                    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        name.uppercase().forEachIndexed { i, letter -> FlapTile(letter, width, i) }
                    }
                }
            }
        }
    }
}

/** Flips in when the name appears. Android skips the animation when the person has turned animations off. */
@Composable
private fun FlapTile(letter: Char, width: Dp, index: Int) {
    val turn = remember(letter) { Animatable(-90f) }
    LaunchedEffect(letter) { turn.animateTo(0f, tween(450, index * 60)) }
    if (letter == ' ') { Box(Modifier.size(width, width * 1.36f)); return }
    Box(Modifier.size(width, width * 1.36f).graphicsLayer { rotationX = turn.value; cameraDistance = 8 * density }.clip(RoundedCornerShape(width * .12f)),
        contentAlignment = Alignment.Center) {
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.weight(1f).fillMaxWidth().background(Color(0xFF10306A)))
            Box(Modifier.weight(1f).fillMaxWidth().background(Color(0xFF071A44)))
        }
        val size = with(LocalDensity.current) { (width * 1.12f).toSp() }
        Text(letter.toString(), color = FlapLetter, fontFamily = Sign, fontWeight = FontWeight.Bold, fontSize = size, lineHeight = size, maxLines = 1, softWrap = false)
        Box(Modifier.fillMaxWidth().height(1.5.dp).background(Color(0xFF020A1F)))
    }
}
