import com.android.build.api.dsl.ApplicationExtension
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after Android and Kotlin plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningProperties = Properties()
val releaseSigningPropertiesFile = rootProject.file("key.properties")
if (releaseSigningPropertiesFile.exists()) {
    releaseSigningPropertiesFile.inputStream().use(releaseSigningProperties::load)
}
val releaseStorePath = System.getenv("ASSETFLOW_ANDROID_STORE_FILE")
    ?: releaseSigningProperties.getProperty("storeFile")
val releaseStoreFile = releaseStorePath?.let { rootProject.file(it) }
val releaseStorePassword = System.getenv("ASSETFLOW_ANDROID_STORE_PASSWORD")
    ?: releaseSigningProperties.getProperty("storePassword")
val releaseKeyPassword = System.getenv("ASSETFLOW_ANDROID_KEY_PASSWORD")
    ?: releaseSigningProperties.getProperty("keyPassword")
val releaseKeyAlias = System.getenv("ASSETFLOW_ANDROID_KEY_ALIAS")
    ?: releaseSigningProperties.getProperty("keyAlias")
val requireReleaseSigning = System.getenv("ASSETFLOW_REQUIRE_RELEASE_SIGNING") == "true"
val hasReleaseSigning = releaseStoreFile?.exists() == true &&
    !releaseStorePassword.isNullOrBlank() &&
    !releaseKeyPassword.isNullOrBlank() &&
    !releaseKeyAlias.isNullOrBlank()

if (requireReleaseSigning && !hasReleaseSigning) {
    throw GradleException(
        "Production Android release signing is required. Configure the owner keystore and ASSETFLOW_ANDROID_* signing values."
    )
}

extensions.configure<ApplicationExtension> {
    namespace = "com.ibrahemsy.asset_flow_flutter"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ibrahemsy.asset_flow_flutter"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (hasReleaseSigning) {
                storeFile = requireNotNull(releaseStoreFile)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Owner-managed signing is used when a keystore is present. Debug signing
            // is only a validation fallback; production release workflow fails closed.
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}
