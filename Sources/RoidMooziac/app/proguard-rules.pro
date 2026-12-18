-keep class app.mooziac.** { *; }
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod

# Keep Room database implementations & automigration constructors in R8 full mode (used by WorkManager's WorkDatabase_Impl)
-keep class * extends androidx.room.RoomDatabase {
    void <init>();
}
-keep class * extends androidx.room.migration.AutoMigrationSpec {
    void <init>();
}

# Keep yt-dlp + FFmpeg JNI / mapper classes
-keep class com.yausername.** { *; }
-dontwarn com.yausername.**

# ZipUtils in yt-dlp's Android common library uses Commons Compress extra-field classes
# through reflection. R8 was changing/removing classes used by ExtraFieldUtils.register(),
# which caused "class ... is not a concrete class" during YoutubeDL.init() in release builds.
-keep class org.apache.commons.compress.archivers.zip.** { *; }
-keep interface org.apache.commons.compress.archivers.zip.** { *; }

# Kotlinx Serialization
-keepclassmembers class kotlinx.serialization.json.** { *; }
-keepclassmembers class * {
    @kotlinx.serialization.Serializable <fields>;
    @kotlinx.serialization.Serializable <methods>;
}
-dontwarn kotlinx.serialization.**

# Suppress non-Android / optional library warnings during R8
-dontwarn org.mozilla.javascript.**
-dontwarn org.slf4j.**
-dontwarn java.lang.instrument.**
-dontwarn java.lang.management.**
-dontwarn javax.naming.**
-dontwarn sun.misc.Unsafe
-dontwarn okhttp3.**
-dontwarn io.ktor.**
-dontwarn com.google.re2j.**
