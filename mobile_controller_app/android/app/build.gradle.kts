import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firma di release: variabili d'ambiente oppure android/key.properties.
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties()
if (keyPropertiesFile.exists()) {
    keyPropertiesFile.inputStream().use { keyProperties.load(it) }
}

fun signingValue(propertyName: String, envName: String): String? {
    val envValue = System.getenv(envName)
    if (!envValue.isNullOrBlank()) return envValue
    return keyProperties.getProperty(propertyName)?.takeIf { it.isNotBlank() }
}

val storeFilePath = signingValue("storeFile", "ANDROID_KEYSTORE_FILE")
val storePasswordValue = signingValue("storePassword", "ANDROID_KEYSTORE_PASSWORD")
val keyAliasValue = signingValue("keyAlias", "ANDROID_KEY_ALIAS")
val keyPasswordValue = signingValue("keyPassword", "ANDROID_KEY_PASSWORD")
val resolvedStoreFile = storeFilePath?.let { path ->
    val candidate = File(path)
    if (candidate.isAbsolute) candidate else rootProject.file(path)
}

val signingMissing = mutableListOf<String>()
if (storeFilePath == null) signingMissing.add("storeFile (ANDROID_KEYSTORE_FILE)")
if (storePasswordValue == null) signingMissing.add("storePassword (ANDROID_KEYSTORE_PASSWORD)")
if (keyAliasValue == null) signingMissing.add("keyAlias (ANDROID_KEY_ALIAS)")
if (keyPasswordValue == null) signingMissing.add("keyPassword (ANDROID_KEY_PASSWORD)")
if (resolvedStoreFile != null && !resolvedStoreFile.isFile) {
    signingMissing.add("file keystore non trovato: ${resolvedStoreFile.absolutePath}")
}

val requestedTasks = gradle.startParameter.taskNames
val releaseTaskRequested = requestedTasks.any { taskPath ->
    val taskName = taskPath.substringAfterLast(':')
    taskName.contains("release", ignoreCase = true) ||
        taskName.equals("assemble", ignoreCase = true) ||
        taskName.equals("build", ignoreCase = true)
}
if (releaseTaskRequested && signingMissing.isNotEmpty()) {
    throw GradleException(
        "Firma di release mancante per il task '${requestedTasks.joinToString(" ")}'. " +
            "Imposta android/key.properties (vedi android/key.properties.example) oppure le variabili " +
            "ANDROID_KEYSTORE_FILE, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD. " +
            "Mancano: ${signingMissing.joinToString(", ")}."
    )
}

android {
    namespace = "com.controlloremoto.mobile_controller_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.controlloremoto.mobile_controller_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signingMissing.isEmpty()) {
            create("release") {
                storeFile = resolvedStoreFile!!
                storePassword = storePasswordValue!!
                keyAlias = keyAliasValue!!
                keyPassword = keyPasswordValue!!
            }
        }
    }

    buildTypes {
        release {
            if (signingMissing.isEmpty()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
