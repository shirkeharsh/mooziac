package app.mooziac.flashback.gl

import android.opengl.GLES30
import android.opengl.GLUtils
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

object GlUtil {
    fun compileProgram(vsSrc: String, fsSrc: String): Int {
        val vs = compileShader(GLES30.GL_VERTEX_SHADER, vsSrc)
        val fs = compileShader(GLES30.GL_FRAGMENT_SHADER, fsSrc)
        val prog = GLES30.glCreateProgram()
        GLES30.glAttachShader(prog, vs)
        GLES30.glAttachShader(prog, fs)
        GLES30.glLinkProgram(prog)
        val linkStatus = IntArray(1)
        GLES30.glGetProgramiv(prog, GLES30.GL_LINK_STATUS, linkStatus, 0)
        if (linkStatus[0] == 0) {
            val log = GLES30.glGetProgramInfoLog(prog)
            GLES30.glDeleteProgram(prog)
            throw RuntimeException("GL link error: $log")
        }
        GLES30.glDeleteShader(vs)
        GLES30.glDeleteShader(fs)
        return prog
    }

    private fun compileShader(type: Int, src: String): Int {
        val shader = GLES30.glCreateShader(type)
        GLES30.glShaderSource(shader, src)
        GLES30.glCompileShader(shader)
        val status = IntArray(1)
        GLES30.glGetShaderiv(shader, GLES30.GL_COMPILE_STATUS, status, 0)
        if (status[0] == 0) {
            val log = GLES30.glGetShaderInfoLog(shader)
            GLES30.glDeleteShader(shader)
            throw RuntimeException("GL compile error: $log")
        }
        return shader
    }

    fun uploadTexture(image: ImageBitmap): Int {
        val ids = IntArray(1)
        GLES30.glGenTextures(1, ids, 0)
        val tex = ids[0]
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR_MIPMAP_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        val bmp = image.asAndroidBitmap()
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, bmp, 0)
        GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
        return tex
    }

    fun floatBuffer(data: FloatArray): FloatBuffer =
        ByteBuffer.allocateDirect(data.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .apply { put(data); position(0) }

    // Unit quad centered at origin (pos xyz + uv st), 2 triangles = 6 verts
    val QUAD_VERTS = floatArrayOf(
        -0.5f, -0.5f, 0f,  0f, 1f,
         0.5f, -0.5f, 0f,  1f, 1f,
         0.5f,  0.5f, 0f,  1f, 0f,
        -0.5f, -0.5f, 0f,  0f, 1f,
         0.5f,  0.5f, 0f,  1f, 0f,
        -0.5f,  0.5f, 0f,  0f, 0f,
    )

    // Unit box centered at origin (pos xyz + normal xyz), 6 faces = 36 verts
    val CUBE_VERTS = floatArrayOf(
        // Front (+Z)
        -0.5f,-0.5f, 0.5f,  0f,0f,1f,  0.5f,-0.5f, 0.5f,  0f,0f,1f,  0.5f, 0.5f, 0.5f,  0f,0f,1f,
        -0.5f,-0.5f, 0.5f,  0f,0f,1f,  0.5f, 0.5f, 0.5f,  0f,0f,1f, -0.5f, 0.5f, 0.5f,  0f,0f,1f,
        // Back (-Z)
         0.5f,-0.5f,-0.5f,  0f,0f,-1f,-0.5f,-0.5f,-0.5f,  0f,0f,-1f,-0.5f, 0.5f,-0.5f,  0f,0f,-1f,
         0.5f,-0.5f,-0.5f,  0f,0f,-1f,-0.5f, 0.5f,-0.5f,  0f,0f,-1f, 0.5f, 0.5f,-0.5f,  0f,0f,-1f,
        // Top (+Y)
        -0.5f, 0.5f, 0.5f,  0f,1f,0f,  0.5f, 0.5f, 0.5f,  0f,1f,0f,  0.5f, 0.5f,-0.5f,  0f,1f,0f,
        -0.5f, 0.5f, 0.5f,  0f,1f,0f,  0.5f, 0.5f,-0.5f,  0f,1f,0f, -0.5f, 0.5f,-0.5f,  0f,1f,0f,
        // Bottom (-Y)
        -0.5f,-0.5f,-0.5f,  0f,-1f,0f, 0.5f,-0.5f,-0.5f,  0f,-1f,0f, 0.5f,-0.5f, 0.5f,  0f,-1f,0f,
        -0.5f,-0.5f,-0.5f,  0f,-1f,0f, 0.5f,-0.5f, 0.5f,  0f,-1f,0f,-0.5f,-0.5f, 0.5f,  0f,-1f,0f,
        // Right (+X)
         0.5f,-0.5f, 0.5f,  1f,0f,0f,  0.5f,-0.5f,-0.5f,  1f,0f,0f,  0.5f, 0.5f,-0.5f,  1f,0f,0f,
         0.5f,-0.5f, 0.5f,  1f,0f,0f,  0.5f, 0.5f,-0.5f,  1f,0f,0f,  0.5f, 0.5f, 0.5f,  1f,0f,0f,
        // Left (-X)
        -0.5f,-0.5f,-0.5f, -1f,0f,0f, -0.5f,-0.5f, 0.5f, -1f,0f,0f, -0.5f, 0.5f, 0.5f, -1f,0f,0f,
        -0.5f,-0.5f,-0.5f, -1f,0f,0f, -0.5f, 0.5f, 0.5f, -1f,0f,0f, -0.5f, 0.5f,-0.5f, -1f,0f,0f,
    )
}
