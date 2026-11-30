plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dz.school.admin"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dz.school.admin"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // النسخ التجريبية تُوقَّع بمفتاح تجريبي غير سرّي محفوظ في المستودع.
    // النسخة النهائية تُوقَّع بمفتاح يُمرَّر عبر متغيرات البيئة من أسرار المستودع.
    signingConfigs {
        create("release") {
            val secretStore = System.getenv("SCHOOL_KEYSTORE_PATH")
            if (secretStore != null && secretStore.isNotEmpty()) {
                storeFile = file(secretStore)
                storePassword = System.getenv("SCHOOL_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("SCHOOL_KEY_ALIAS")
                keyPassword = System.getenv("SCHOOL_KEY_PASSWORD")
            } else {
                storeFile = rootProject.file("../../../tool/signing/preview.jks")
                storePassword = "schoolpreview"
                keyAlias = "preview"
                keyPassword = "schoolpreview"
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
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

dependencies {
    // ماسح الباركود الأصلي في الهاتف (خدمات Google Play): يقرّب وحده ويقرأ الرموز الصغيرة والمقلوبة.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}

// إشعارات الدفع (Firebase): إضافة google-services تقرأ app/google-services.json وتولّد منه إعداد
// Firebase. دون الملف لا تُطبَّق الإضافة فيُبنى التطبيق كما كان وتبقى الإشعارات معطّلة
// (FIREBASE_PUSH_ENABLED). الملف يضعه مسار البناء من الأسرار ويحجبه .gitignore.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
