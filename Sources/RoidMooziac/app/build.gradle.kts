import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    alias(libs.plugins.compose.compiler)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "app.mooziac"
    compileSdk = 36

    defaultConfig {
        applicationId = "app.mooziac.android"
        minSdk = 26
        targetSdk = 36
        resourceConfigurations += listOf("en")
        versionCode = (project.findProperty("mooziac.versionCode") as String?)?.toIntOrNull() ?: 1
        versionName = (project.findProperty("mooziac.versionName") as String?) ?: "1.0.0"
        val updateUrl = (project.findProperty("mooziac.updateUrl") as String?)
            ?: "https://api.github.com/repos/shirkeharsh/mooziac/releases/latest"
        buildConfigField("String", "UPDATE_MANIFEST_URL", "\"${updateUrl.replace("\"", "\\\"")}\"")
    }

    splits {
        abi {
            isEnable = true
            reset()
            include("arm64-v8a", "armeabi-v7a")
            isUniversalApk = true
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        create("raw") {
            initWith(getByName("release"))
            isMinifyEnabled = false
            isShrinkResources = false
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += listOf("release")
        }
        debug {
            applicationIdSuffix = ".debug"
            buildConfigField("String", "UPDATE_MANIFEST_URL", "\"\"")
            isDebuggable = true
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    kotlin {
        jvmToolchain(21)
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_21)
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
            excludes += "META-INF/INDEX.LIST"
            excludes += "META-INF/DEPENDENCIES"
            excludes += "META-INF/NOTICE.md"
            excludes += "META-INF/LICENSE.md"
        }
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    implementation(project(":core-innertube"))
    implementation(project(":core-lyrics"))

    // Compose + Material 3 + Liquid Glass + Mesh Gradient
    implementation(libs.activity)
    implementation(libs.compose.runtime)
    implementation(libs.compose.foundation)
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.util)
    implementation(libs.compose.animation)
    implementation(libs.compose.reorderable)
    implementation(libs.material3)
    implementation("androidx.compose.material:material-icons-core:1.7.8")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation(libs.viewmodel)
    implementation(libs.viewmodel.compose)
    implementation(libs.lifecycle.process)
    implementation(libs.work.runtime.ktx)
    implementation(libs.backdrop)
    implementation(libs.fletchmckee.liquid)
    implementation(libs.kyant.shapes)

    // Media3 (Single Engine: Audio, 4K Video, PiP, Cache, Local Trimmer)
    implementation(libs.media3)
    implementation(libs.media3.session)
    implementation(libs.media3.hls)
    implementation(libs.media3.ui)
    implementation(libs.media3.okhttp)
    implementation("androidx.media3:media3-transformer:1.7.1")
    implementation("androidx.media3:media3-exoplayer-dash:1.7.1")
    implementation(libs.coroutines.guava)
    implementation(libs.guava)

    // Images & Palette
    implementation(libs.coil)
    implementation(libs.coil.network.okhttp)
    implementation(libs.palette)

    // Storage, Networking, Logging
    implementation(libs.datastore)
    implementation("androidx.security:security-crypto:1.1.0-alpha06")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation(libs.ktor.client.core)
    implementation(libs.ktor.client.okhttp)
    implementation(libs.ktor.serialization.json)
    implementation(libs.timber)
    implementation("androidx.collection:collection-ktx:1.5.0")

    // yt-dlp + FFmpeg songs & video downloader
    implementation(libs.youtubedl.android.library)
    implementation(libs.youtubedl.android.ffmpeg)

    coreLibraryDesugaring(libs.desugaring)
}
