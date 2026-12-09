package dev.openchatui.harness

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import dev.openchatui.ui.foundation.PreviewPhotoSample
import java.io.ByteArrayOutputStream
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random

/** Sample photos drawn at launch so the camera and Photos drawers look real on a fresh emulator. */
object SamplePhotos {
    private const val SIZE = 1024
    private const val JPEG_QUALITY = 92

    private class Scene(val id: String, val title: String, val top: Int, val bottom: Int, val draw: Canvas.(Paint) -> Unit)

    private val scenes = listOf(
        Scene("sample-beach", "Beach", rgb(0.36, 0.73, 0.93), rgb(0.96, 0.86, 0.62)) { paint -> beach(paint) },
        Scene("sample-mountains", "Mountains", rgb(0.98, 0.62, 0.45), rgb(0.35, 0.30, 0.55)) { paint -> mountains(paint) },
        Scene("sample-forest", "Forest", rgb(0.62, 0.82, 0.58), rgb(0.12, 0.35, 0.24)) { paint -> forest(paint) },
        Scene("sample-city", "City at night", rgb(0.10, 0.12, 0.30), rgb(0.55, 0.30, 0.60)) { paint -> city(paint) },
        Scene("sample-snow", "Snow day", rgb(0.86, 0.93, 0.99), rgb(0.55, 0.70, 0.88)) { paint -> snow(paint) },
        Scene("sample-desert", "Desert", rgb(0.99, 0.80, 0.45), rgb(0.85, 0.45, 0.25)) { paint -> desert(paint) },
        Scene("sample-lake", "Lake", rgb(0.70, 0.86, 0.95), rgb(0.18, 0.42, 0.62)) { paint -> lake(paint) },
        Scene("sample-garden", "Garden", rgb(0.98, 0.78, 0.84), rgb(0.45, 0.66, 0.40)) { paint -> garden(paint) },
        Scene("sample-stars", "Night sky", rgb(0.05, 0.06, 0.16), rgb(0.20, 0.18, 0.42)) { paint -> nightSky(paint) },
    )

    /** Renders every scene as a JPEG. Call off the main thread; it takes a few hundred milliseconds. */
    fun make(): List<PreviewPhotoSample> = scenes.map { scene ->
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(0f, 0f, 0f, SIZE.toFloat(), scene.top, scene.bottom, Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, SIZE.toFloat(), SIZE.toFloat(), paint)
        paint.shader = null
        scene.draw(canvas, paint)
        // Soft light from the top-left corner, like the iOS scenes.
        paint.shader = RadialGradient(0f, 0f, SIZE * 0.8f, Color.argb(90, 255, 255, 255), Color.TRANSPARENT, Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, SIZE.toFloat(), SIZE.toFloat(), paint)
        paint.shader = null
        val output = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, output)
        bitmap.recycle()
        PreviewPhotoSample(id = scene.id, title = scene.title, data = output.toByteArray(), mimeType = "image/jpeg")
    }

    // Scenes

    private fun Canvas.beach(paint: Paint) {
        fill(paint, rgb(1.0, 0.93, 0.62)) { drawCircle(780f, 230f, 95f, it) }
        fill(paint, rgb(0.13, 0.52, 0.78)) { drawRect(0f, 560f, SIZE.toFloat(), 700f, it) }
        fill(paint, Color.argb(120, 255, 255, 255)) { for (x in 0 until SIZE step 140) drawRoundRect(RectF(x + 20f, 610f, x + 90f, 618f), 4f, 4f, it) }
        fill(paint, rgb(0.96, 0.86, 0.62)) { drawPath(wave(690f, 18f, 1.2f, SIZE.toFloat()), it) }
        // Umbrella.
        fill(paint, rgb(0.42, 0.33, 0.25)) { drawRect(436f, 470f, 448f, 820f, it) }
        val canopy = RectF(250f, 380f, 634f, 620f)
        fill(paint, rgb(0.93, 0.38, 0.32)) { drawArc(canopy, 180f, 180f, true, it) }
        fill(paint, Color.WHITE) { for (start in listOf(216f, 288f)) drawArc(canopy, start, 36f, true, it) }
        fill(paint, Color.argb(60, 0, 0, 0)) { drawOval(RectF(300f, 820f, 600f, 850f), it) }
    }

    private fun Canvas.mountains(paint: Paint) {
        fill(paint, rgb(1.0, 0.85, 0.6)) { drawCircle(512f, 470f, 120f, it) }
        fill(paint, rgb(0.42, 0.33, 0.55)) { drawPath(ridge(listOf(0f to 640f, 220f to 380f, 420f to 600f, 640f to 330f, 860f to 560f, 1024f to 440f)), it) }
        fill(paint, Color.argb(220, 255, 255, 255)) {
            drawPath(polygon(640f to 330f, 690f to 392f, 660f to 384f, 628f to 410f, 600f to 380f), it)
            drawPath(polygon(220f to 380f, 262f to 432f, 236f to 428f, 210f to 446f, 186f to 420f), it)
        }
        fill(paint, rgb(0.16, 0.15, 0.28)) { drawPath(ridge(listOf(0f to 760f, 180f to 620f, 380f to 740f, 600f to 600f, 820f to 720f, 1024f to 640f)), it) }
    }

    private fun Canvas.forest(paint: Paint) {
        val random = Random(7)
        for (row in 0 until 3) {
            val base = 620f + row * 140f
            val shade = 0.45 - row * 0.12
            for (index in 0 until 7) {
                val x = index * 170f + random.nextFloat() * 60f - 40f + row * 50f
                val height = 260f + random.nextFloat() * 120f - row * 20f
                fill(paint, rgb(0.07, shade, 0.2 + row * 0.02)) { drawPath(polygon(x to base, x + 70f to base - height, x + 140f to base), it) }
                fill(paint, rgb(0.3, 0.2, 0.12)) { drawRect(x + 62f, base, x + 78f, base + 30f, it) }
            }
        }
    }

    private fun Canvas.city(paint: Paint) {
        val random = Random(11)
        fill(paint, rgb(0.98, 0.94, 0.8)) { drawCircle(820f, 200f, 60f, it) }
        var x = 0f
        while (x < SIZE) {
            val width = 110f + random.nextFloat() * 70f
            val top = 380f + random.nextFloat() * 300f
            fill(paint, rgb(0.07, 0.08, 0.18)) { drawRect(x, top, x + width - 8f, SIZE.toFloat(), it) }
            var y = top + 26f
            while (y < SIZE - 30f) {
                var wx = x + 16f
                while (wx < x + width - 34f) {
                    if (random.nextFloat() < 0.55f) fill(paint, rgb(0.98, 0.84, 0.45)) { drawRect(wx, y, wx + 14f, y + 20f, it) }
                    wx += 28f
                }
                y += 40f
            }
            x += width
        }
    }

    private fun Canvas.snow(paint: Paint) {
        fill(paint, Color.WHITE) { drawPath(wave(760f, 40f, 0.8f, SIZE.toFloat()), it) }
        val random = Random(3)
        repeat(26) { _ ->
            val cx = random.nextFloat() * SIZE
            val cy = random.nextFloat() * 700f
            val radius = 8f + random.nextFloat() * 22f
            stroke(paint, Color.argb(230, 255, 255, 255), radius / 4f) {
                for (arm in 0 until 6) {
                    val angle = Math.PI / 3 * arm
                    drawLine(cx, cy, cx + (cos(angle) * radius).toFloat(), cy + (sin(angle) * radius).toFloat(), it)
                }
            }
        }
        // A big flake front and center.
        stroke(paint, Color.WHITE, 16f) {
            for (arm in 0 until 6) {
                val angle = Math.PI / 3 * arm
                val ex = 512f + (cos(angle) * 170).toFloat()
                val ey = 440f + (sin(angle) * 170).toFloat()
                drawLine(512f, 440f, ex, ey, it)
                val bx = 512f + (cos(angle) * 110).toFloat()
                val by = 440f + (sin(angle) * 110).toFloat()
                for (side in listOf(-0.6, 0.6)) {
                    drawLine(bx, by, bx + (cos(angle + side) * 50).toFloat(), by + (sin(angle + side) * 50).toFloat(), it)
                }
            }
        }
    }

    private fun Canvas.desert(paint: Paint) {
        fill(paint, rgb(1.0, 0.95, 0.75)) { drawCircle(512f, 360f, 150f, it) }
        fill(paint, rgb(0.93, 0.62, 0.33)) { drawPath(wave(640f, 50f, 0.6f, SIZE.toFloat()), it) }
        fill(paint, rgb(0.78, 0.42, 0.22)) { drawPath(wave(780f, 40f, 0.9f, SIZE.toFloat(), phase = 1.4f), it) }
        // Cactus.
        fill(paint, rgb(0.22, 0.45, 0.28)) {
            drawRoundRect(RectF(760f, 520f, 800f, 800f), 20f, 20f, it)
            drawRoundRect(RectF(712f, 600f, 744f, 690f), 16f, 16f, it)
            drawRect(712f, 670f, 780f, 694f, it)
            drawRoundRect(RectF(816f, 570f, 848f, 650f), 16f, 16f, it)
            drawRect(780f, 630f, 848f, 654f, it)
        }
    }

    private fun Canvas.lake(paint: Paint) {
        fill(paint, rgb(0.28, 0.48, 0.42)) { drawPath(ridge(listOf(0f to 560f, 260f to 470f, 520f to 540f, 760f to 460f, 1024f to 540f)), it) }
        fill(paint, rgb(0.18, 0.42, 0.62)) { drawRect(0f, 560f, SIZE.toFloat(), SIZE.toFloat(), it) }
        fill(paint, Color.argb(90, 255, 255, 255)) { for (row in 0 until 6) drawRoundRect(RectF(120f + row * 37f, 640f + row * 60f, 380f + row * 90f, 646f + row * 60f), 3f, 3f, it) }
        // Sailboat.
        fill(paint, Color.WHITE) {
            drawPath(polygon(520f to 300f, 520f to 610f, 340f to 610f), it)
            drawPath(polygon(536f to 340f, 536f to 610f, 660f to 610f), it)
        }
        fill(paint, rgb(0.55, 0.22, 0.18)) { drawPath(polygon(320f to 630f, 690f to 630f, 640f to 690f, 370f to 690f), it) }
    }

    private fun Canvas.garden(paint: Paint) {
        val random = Random(5)
        fill(paint, rgb(0.36, 0.56, 0.32)) { drawPath(wave(720f, 30f, 1.0f, SIZE.toFloat()), it) }
        repeat(9) { index ->
            val cx = 90f + index * 108f + random.nextFloat() * 30f
            val cy = 560f + random.nextFloat() * 220f
            stroke(paint, rgb(0.25, 0.48, 0.24), 8f) { drawLine(cx, cy, cx, SIZE.toFloat(), it) }
            val petals = if (index % 2 == 0) rgb(0.92, 0.30, 0.48) else rgb(1.0, 0.86, 0.95)
            val radius = 34f + random.nextFloat() * 18f
            fill(paint, petals) {
                for (petal in 0 until 6) {
                    val angle = Math.PI / 3 * petal
                    drawCircle(cx + (cos(angle) * radius * 0.8).toFloat(), cy + (sin(angle) * radius * 0.8).toFloat(), radius * 0.55f, it)
                }
            }
            fill(paint, rgb(1.0, 0.8, 0.3)) { drawCircle(cx, cy, radius * 0.42f, it) }
        }
    }

    private fun Canvas.nightSky(paint: Paint) {
        val random = Random(9)
        repeat(140) { _ ->
            val alpha = 120 + random.nextInt(135)
            fill(paint, Color.argb(alpha, 255, 250, 225)) { drawCircle(random.nextFloat() * SIZE, random.nextFloat() * 820f, 1.5f + random.nextFloat() * 3f, it) }
        }
        // Crescent moon: a full disc with a sky-colored disc offset over it.
        fill(paint, rgb(0.96, 0.92, 0.70)) { drawCircle(560f, 400f, 150f, it) }
        fill(paint, rgb(0.11, 0.11, 0.27)) { drawCircle(630f, 350f, 140f, it) }
        fill(paint, rgb(0.06, 0.06, 0.14)) { drawPath(ridge(listOf(0f to 900f, 300f to 820f, 640f to 880f, 1024f to 800f)), it) }
    }

    // Drawing helpers

    private inline fun fill(paint: Paint, color: Int, block: (Paint) -> Unit) {
        paint.style = Paint.Style.FILL
        paint.color = color
        block(paint)
    }

    private inline fun stroke(paint: Paint, color: Int, width: Float, block: (Paint) -> Unit) {
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = width
        paint.strokeCap = Paint.Cap.ROUND
        paint.color = color
        block(paint)
        paint.style = Paint.Style.FILL
    }

    private fun polygon(vararg points: Pair<Float, Float>): Path = Path().apply {
        moveTo(points[0].first, points[0].second)
        for (index in 1 until points.size) lineTo(points[index].first, points[index].second)
        close()
    }

    /** A ridge line through [points], closed along the bottom edge. */
    private fun ridge(points: List<Pair<Float, Float>>): Path = Path().apply {
        moveTo(0f, SIZE.toFloat())
        for ((x, y) in points) lineTo(x, y)
        lineTo(SIZE.toFloat(), SIZE.toFloat())
        close()
    }

    /** A gentle sine-wave horizon at [baseline], filled down to the bottom edge. */
    private fun wave(baseline: Float, amplitude: Float, frequency: Float, width: Float, phase: Float = 0f): Path = Path().apply {
        moveTo(0f, SIZE.toFloat())
        var x = 0f
        while (x <= width) {
            lineTo(x, baseline + amplitude * sin(x / width * Math.PI.toFloat() * 2f * frequency + phase))
            x += 8f
        }
        lineTo(width, SIZE.toFloat())
        close()
    }

    private fun rgb(red: Double, green: Double, blue: Double): Int =
        Color.rgb((red * 255).toInt(), (green * 255).toInt(), (blue * 255).toInt())
}
