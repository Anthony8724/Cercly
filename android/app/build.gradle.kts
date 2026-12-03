import com.android.build.api.variant.HostTestBuilder
import java.security.KeyStore
import java.security.MessageDigest
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services") version "4.6.0" apply false
}

val encodedDartDefines = (project.findProperty("dart-defines") as? String).orEmpty()
    .split(",").filter { it.isNotEmpty() }
val firebaseBuildDefines = encodedDartDefines.mapNotNull { encoded ->
    runCatching { String(Base64.getDecoder().decode(encoded)) }.getOrNull()
}
val firebaseUiEvaluation = "CERCLY_UI_EVALUATION=true" in firebaseBuildDefines
val firebaseDemoRelease = "CERCLY_DEMO_RELEASE=true" in firebaseBuildDefines
val isLocalAndroidQa = "CERCLY_ANDROID_LOCAL_QA=true" in firebaseBuildDefines
val isLocalProximityQa = "CERCLY_ANDROID_PROXIMITY_QA=true" in firebaseBuildDefines
val isLocalBillingQa = "CERCLY_ANDROID_BILLING_QA=true" in firebaseBuildDefines
val isBillingLicenseQa = "CERCLY_ANDROID_BILLING_LICENSE_QA=true" in firebaseBuildDefines
val isBillingLicenseRelease = "CERCLY_ANDROID_BILLING_LICENSE_RELEASE=true" in firebaseBuildDefines
val isBillingUsbQa = "CERCLY_ANDROID_BILLING_USB_QA=true" in firebaseBuildDefines
val hasBillingQa = isLocalBillingQa || isBillingLicenseQa || isBillingUsbQa
val recognitionDefine = "CERCLY_ANDROID_BILLING_RECOGNITION"
val isBillingRecognition = firebaseBuildDefines.any { it.substringBefore("=") == recognitionDefine }
val functionalDefine = "CERCLY_ANDROID_BILLING_FUNCTIONAL"
val releaseDefine = "CERCLY_ANDROID_RELEASE_103"
val isIntegrated = firebaseBuildDefines.any { it.substringBefore("=") == releaseDefine }
val willIncludeGeofencing = isIntegrated && "CERCLY_103_GEOFENCING=true" in firebaseBuildDefines
val isBillingFunctional = isIntegrated || firebaseBuildDefines.any { it.substringBefore("=") == functionalDefine }
val release110Defines = setOf("CERCLY_CALIFICACIONES", "CERCLY_BUSQUEDA_V2", "CERCLY_OFERTAS")
if (isBillingRecognition || isBillingFunctional) {
    val toolDefines = mapOf(
        "FLUTTER_VERSION" to Regex("[0-9]+\\.[0-9]+\\.[0-9]+(?:[-+.][0-9A-Za-z.-]{1,20})?"),
        "FLUTTER_CHANNEL" to Regex("stable|beta|master|main|dev"),
        "FLUTTER_GIT_URL" to Regex("https://github\\.com/flutter/flutter(?:\\.git)?"),
        "FLUTTER_FRAMEWORK_REVISION" to Regex("[0-9a-f]{7,40}"),
        "FLUTTER_ENGINE_REVISION" to Regex("[0-9a-f]{7,40}"),
        "FLUTTER_DART_VERSION" to Regex("[0-9]+\\.[0-9]+\\.[0-9]+(?:[-+.][0-9A-Za-z.-]{1,20})?"),
    )
    val defines = firebaseBuildDefines.associate { it.substringBefore("=") to it.substringAfter("=", "") }
    val perfil = if (isBillingFunctional) "Billing funcional" else "Reconocimiento Billing"
    val permitidos = if (isBillingFunctional) toolDefines + mapOf(
        (if (isIntegrated) releaseDefine else functionalDefine) to Regex("true"),
        "SUPABASE_URL" to Regex.escape("https://aimubazregckmjchnszf.supabase.co").toRegex(),
        "SUPABASE_PUBLISHABLE_KEY" to Regex("sb_publishable_[A-Za-z0-9_-]+"),
        "AUTH_GOOGLE_ENABLED" to Regex("true|false"),
        "AUTH_MICROSOFT_ENABLED" to Regex("true|false"),
        "AUTH_FACEBOOK_ENABLED" to Regex("true|false"),
        "AUTH_PHONE_ENABLED" to Regex("true|false"),
        "FLUTTER_BUILD_NAME" to if (isIntegrated) Regex("1\\.0\\.3|1\\.1\\.[01]") else Regex("1\\.0\\.3"),
        "FLUTTER_BUILD_NUMBER" to if (isIntegrated) Regex("30|31|32") else Regex("30"),
    ) + (if (isIntegrated) {
        mapOf("CERCLY_103_GEOFENCING" to Regex("true|false")) +
            release110Defines.associateWith { Regex("true|false") }
    } else emptyMap())
    else toolDefines + (recognitionDefine to Regex("true"))
    val requeridos = if (isBillingFunctional) {
        setOf(if (isIntegrated) releaseDefine else functionalDefine, "SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY")
    } else setOf(recognitionDefine)
    if (encodedDartDefines.size != defines.size || !defines.keys.containsAll(requeridos) ||
        defines.any { (key, value) -> permitidos[key]?.matches(value) != true }) {
        val mensaje = if (isBillingFunctional) "requiere solo la configuración pública de Alpha y sus banderas autorizadas."
            else "admite una sola bandera Cercly y metadatos estándar de Flutter."
        throw GradleException("$perfil $mensaje")
    }
    val repo = rootProject.projectDir.parentFile.toPath()
    val esperado = if (isBillingFunctional) "lib/main.dart" else "lib/billing_recognition.dart"
    val target = (project.findProperty("target") as? String)?.let { repo.resolve(it).normalize() }
    if ((!isBillingFunctional || target != null) && target != repo.resolve(esperado)) {
        throw GradleException("$perfil requiere --target=$esperado.")
    }
}
if (isLocalBillingQa && (!isLocalAndroidQa || isLocalProximityQa ||
        "CERCLY_OWNER_LOCAL_SIMULATION=true" in firebaseBuildDefines ||
        "CERCLY_DIFUSION_PATROCINADA=true" in firebaseBuildDefines)) {
    throw GradleException("Billing QA requiere el APK local aislado y su propia configuración.")
}
if (isLocalProximityQa && !isLocalAndroidQa) {
    throw GradleException("La proximidad de prueba requiere el APK debug local.")
}

// Firebase is configured only for registered Production/Staging application IDs.
// UI Evaluation and Demo deliberately remain Firebase-free.
if (!firebaseUiEvaluation && !firebaseDemoRelease && !isLocalAndroidQa && !isBillingLicenseQa && !isBillingUsbQa && !isBillingRecognition && (!isBillingFunctional || isIntegrated)) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.cercly.cercly"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.cercly.cercly"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (isBillingRecognition && (versionCode != 29 || versionName != "1.0.2")) {
            throw GradleException("Reconocimiento Billing requiere la versión provisional 1.0.2 (29).")
        }
        val isRelease103Version = versionCode == 30 && versionName == "1.0.3"
        val isRelease110Version = isIntegrated && ((versionCode == 31 && versionName == "1.1.0") ||
            (versionCode == 32 && versionName == "1.1.1"))
        if (isBillingFunctional && !isRelease103Version && !isRelease110Version) {
            if (isIntegrated) {
                throw GradleException("El perfil integrado requiere Cercly 1.0.3 (30), 1.1.0 (31) o 1.1.1 (32).")
            }
            throw GradleException("Billing funcional requiere la versión provisional 1.0.3 (30).")
        }
        if (isIntegrated) {
            val defines = firebaseBuildDefines.associate { it.substringBefore("=") to it.substringAfter("=", "") }
            if (defines["FLUTTER_BUILD_NAME"]?.let { it != versionName } == true ||
                defines["FLUTTER_BUILD_NUMBER"]?.let { it != versionCode.toString() } == true) {
                throw GradleException("La versión de los parámetros Flutter debe coincidir con la versión del AAB.")
            }
            if (!isRelease110Version && release110Defines.any { it in defines }) {
                throw GradleException("Las banderas de calificaciones, búsqueda v2 y ofertas requieren Cercly 1.1.0 (31) o 1.1.1 (32).")
            }
        }
    }

    val dartDefineEntries = firebaseBuildDefines
    val isUiEvaluation = "CERCLY_UI_EVALUATION=true" in dartDefineEntries
    val isDemoRelease = "CERCLY_DEMO_RELEASE=true" in dartDefineEntries
    val isPrivateProximity = "CERCLY_PRIVATE_PROXIMITY=true" in dartDefineEntries
    val isCerclyStaging = "CERCLY_STAGING=true" in dartDefineEntries
    // Ninguna variante cliente puede empaquetar credenciales del servidor.
    val privateDefinePrefixes = listOf(
        "ORS_API_KEY=", "SUPABASE_SERVICE_ROLE_KEY=", "SUPABASE_SECRET_KEY=",
        "DATABASE_URL=", "DB_PASSWORD=", "POSTGRES_PASSWORD=",
        "CERCLY_PLAY_", "GOOGLE_APPLICATION_CREDENTIALS=", "GOOGLE_PRIVATE_KEY=",
    )
    if (dartDefineEntries.any { entry ->
        privateDefinePrefixes.any { entry.startsWith(it) } && entry.substringAfter("=").isNotBlank()
    }) {
        throw GradleException("La aplicación no admite secretos de servidor en dart-defines.")
    }
    if (!isUiEvaluation && "CERCLY_RUTAS_SIMULADAS=true" in dartDefineEntries) {
        throw GradleException("Las rutas simuladas no se admiten en una variante pública.")
    }
    val configuredSupabaseUrl = dartDefineEntries
        .firstOrNull { it.startsWith("SUPABASE_URL=") }
        ?.substringAfter("=")
    val configuredPublishableKey = dartDefineEntries
        .firstOrNull { it.startsWith("SUPABASE_PUBLISHABLE_KEY=") }
        ?.substringAfter("=")

    if (isBillingUsbQa) {
        val claves = dartDefineEntries.map { it.substringBefore("=") }
        val ca = dartDefineEntries.singleOrNull { it.startsWith("CERCLY_BILLING_USB_CA_DER_BASE64=") }
            ?.substringAfter("=").orEmpty()
        if (isLocalAndroidQa || isLocalBillingQa || isLocalProximityQa || isBillingLicenseQa ||
            isBillingLicenseRelease || isCerclyStaging || isUiEvaluation || isDemoRelease ||
            isPrivateProximity || "CERCLY_OWNER_LOCAL_SIMULATION=true" in dartDefineEntries ||
            "CERCLY_DIFUSION_PATROCINADA=true" in dartDefineEntries ||
            claves.size != claves.toSet().size || configuredSupabaseUrl != "https://127.0.0.1:9443" ||
            configuredPublishableKey?.matches(Regex("sb_publishable_[A-Za-z0-9_-]+")) != true ||
            !ca.matches(Regex("[A-Za-z0-9+/]{200,8192}={0,2}"))
        ) {
            throw GradleException("Billing USB QA requiere su origen HTTPS local, una CA de ensayo y configuración exclusiva.")
        }
        sourceSets.getByName("debug").manifest.srcFile("src/billingLicenseQa/AndroidManifest.xml")
    }

    if (isBillingFunctional) {
        sourceSets.getByName("release").manifest.srcFile(when {
            willIncludeGeofencing -> "src/release103/AndroidManifest-geofencing.xml"
            isIntegrated -> "src/release103/AndroidManifest.xml"
            else -> "src/billingLicenseQa/AndroidManifest.xml"
        })
    }
    if (isBillingLicenseRelease && !isBillingLicenseQa) {
        throw GradleException("La variante release de licencia requiere el perfil Billing de licencia.")
    }
    if (isBillingLicenseQa) {
        val clavesRequeridas = listOf(
            "SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF",
            "CERCLY_ANDROID_BILLING_LICENSE_VERSION_CODE",
        )
        val clavesDefinidas = dartDefineEntries.map { it.substringBefore("=") }
        val ref = dartDefineEntries.singleOrNull { it.startsWith("CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF=") }
            ?.substringAfter("=").orEmpty()
        val versionReservada = dartDefineEntries.singleOrNull { it.startsWith("CERCLY_ANDROID_BILLING_LICENSE_VERSION_CODE=") }
            ?.substringAfter("=")?.toIntOrNull()
        if (isLocalAndroidQa || isLocalBillingQa || isLocalProximityQa ||
            isCerclyStaging || isUiEvaluation || isDemoRelease || isPrivateProximity ||
            "CERCLY_OWNER_LOCAL_SIMULATION=true" in dartDefineEntries ||
            "CERCLY_DIFUSION_PATROCINADA=true" in dartDefineEntries ||
            clavesDefinidas.size != clavesDefinidas.toSet().size ||
            !clavesDefinidas.containsAll(clavesRequeridas) ||
            !ref.matches(Regex("[a-z0-9]{20}")) ||
            ref in listOf("aimubazregckmjchnszf", "dlajxviqhkdcqnmczhvr") ||
            configuredSupabaseUrl != "https://$ref.supabase.co" ||
            configuredPublishableKey?.matches(Regex("sb_publishable_[A-Za-z0-9_-]+")) != true
        ) {
            throw GradleException("Billing de licencia requiere un proyecto Supabase dedicado, Auth aislado y un único valor por parámetro.")
        }
        if (versionReservada == null || versionReservada !in 29..2_100_000_000 ||
            versionReservada != flutter.versionCode
        ) {
            throw GradleException("Indica el mismo código reservado en Play y en --build-number, superior a 28.")
        }
        sourceSets.getByName(if (isBillingLicenseRelease) "release" else "debug")
            .manifest.srcFile("src/billingLicenseQa/AndroidManifest.xml")
    }

    if (isLocalAndroidQa) {
        if (isCerclyStaging || isUiEvaluation || isDemoRelease || isPrivateProximity ||
            configuredSupabaseUrl != "http://127.0.0.1:54321" ||
            configuredPublishableKey?.startsWith("sb_publishable_") != true
        ) {
            throw GradleException("QA Android requiere Supabase local por loopback y una clave publicable.")
        }
        sourceSets.getByName("debug").apply {
            manifest.srcFile(when {
                isLocalBillingQa -> "src/localBillingQa/AndroidManifest.xml"
                isLocalProximityQa -> "src/localProximityQa/AndroidManifest.xml"
                else -> "src/localQa/AndroidManifest.xml"
            })
            res.srcDir("src/localQa/res")
        }
    }

    fun String.asBuildConfigString(): String =
        "\"${replace("\\", "\\\\").replace("\"", "\\\"")}\""

    defaultConfig {
        buildConfigField("boolean", "CERCLY_STAGING", isCerclyStaging.toString())
        buildConfigField(
            "String",
            "STAGING_SUPABASE_URL",
            if (isCerclyStaging) configuredSupabaseUrl!!.asBuildConfigString() else "\"\"",
        )
        buildConfigField(
            "String",
            "STAGING_SUPABASE_PUBLISHABLE_KEY",
            if (isCerclyStaging) configuredPublishableKey!!.asBuildConfigString() else "\"\"",
        )
    }

    // No build-time flag may activate the unvalidated Production candidate.
    if (isPrivateProximity) {
        throw GradleException("Production proximity remains disabled pending separate validation.")
    }
    val testKotlin = when {
        isBillingRecognition -> "src/billingRecognitionTest/kotlin"
        isCerclyStaging -> "src/stagingTest/kotlin"
        else -> "src/productionCandidateTest/kotlin"
    }
    sourceSets.getByName("test").kotlin.srcDir(testKotlin)
    // One implementation per build. Public builds compile the receiver but the
    // main manifest keeps it disabled and requests no background permission.
    val mainKotlin = when {
        isBillingRecognition -> "src/billingRecognition/kotlin"
        isCerclyStaging -> "src/staging/kotlin"
        else -> "src/productionCandidate/kotlin"
    }
    sourceSets.getByName("main").kotlin.setSrcDirs(listOf(mainKotlin))
    if (isBillingRecognition) {
        testBuildType = "release"
        sourceSets.getByName("main").manifest.srcFile("src/billingRecognition/AndroidManifest.xml")
    }
    if (!isCerclyStaging && !isBillingRecognition) {
        sourceSets.getByName("main").kotlin.srcDir(
            if (hasBillingQa || isIntegrated) "src/localBillingQa/kotlin" else "src/noBilling/kotlin",
        )
    }
    defaultConfig {
        buildConfigField("boolean", "PROXIMITY_LOCAL_QA", isLocalProximityQa.toString())
        buildConfigField("boolean", "PROXIMITY_RELEASE_103", willIncludeGeofencing.toString())
        buildConfigField("boolean", "BILLING_LICENSE_QA", isBillingLicenseQa.toString())
        buildConfigField("boolean", "BILLING_USB_QA", isBillingUsbQa.toString())
        buildConfigField("String", "PROXIMITY_URL", if (isLocalProximityQa || willIncludeGeofencing) configuredSupabaseUrl!!.asBuildConfigString() else "\"\"")
        buildConfigField("String", "PROXIMITY_KEY", if (isLocalProximityQa || willIncludeGeofencing) configuredPublishableKey!!.asBuildConfigString() else "\"\"")
    }

    if (isCerclyStaging) {
        sourceSets.getByName("main").manifest.srcFile("src/staging/AndroidManifest.xml")
        if (isUiEvaluation || isDemoRelease) {
            throw GradleException("CERCLY_STAGING no se combina con builds de evaluación/demo.")
        }
        if (configuredSupabaseUrl != "https://dlajxviqhkdcqnmczhvr.supabase.co") {
            throw GradleException("El APK STAGING requiere exclusivamente la URL de Supabase Staging.")
        }
        if (configuredPublishableKey.isNullOrBlank() ||
            !configuredPublishableKey.startsWith("sb_publishable_") ||
            dartDefineEntries.any {
                it.startsWith("SUPABASE_SERVICE_ROLE_KEY=") ||
                    it.startsWith("SUPABASE_SECRET_KEY=") ||
                    it.startsWith("DATABASE_URL=") ||
                    it.startsWith("DB_PASSWORD=") ||
                    it.startsWith("POSTGRES_PASSWORD=")
            }
        ) {
            throw GradleException("El APK STAGING requiere solo una clave publicable y no admite secretos de servidor.")
        }
    } else if (configuredSupabaseUrl == "https://dlajxviqhkdcqnmczhvr.supabase.co") {
        throw GradleException("La URL de Staging requiere CERCLY_STAGING para evitar un APK indistinguible de Production.")
    }

    if (isDemoRelease && !isUiEvaluation) {
        throw GradleException(
            "CERCLY_DEMO_RELEASE requiere CERCLY_UI_EVALUATION para impedir conexiones remotas.",
        )
    }
    if (isLocalAndroidQa) {
        defaultConfig {
            applicationIdSuffix = ".localqa"
            manifestPlaceholders["appLabel"] = "Cercly QA local"
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly.localqa"
        }
    } else if (isBillingUsbQa) {
        defaultConfig {
            manifestPlaceholders["appLabel"] = "Cercly · Billing USB QA"
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly.billingusbqa"
        }
    } else if (isBillingLicenseQa) {
        defaultConfig {
            manifestPlaceholders["appLabel"] = "Cercly · Licencia QA"
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly.billingqa"
        }
    } else if (isCerclyStaging) {
        defaultConfig {
            applicationIdSuffix = ".staging"
            manifestPlaceholders["appLabel"] = "Cercly STAGING"
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly.staging"
        }
    } else if (isUiEvaluation) {
        defaultConfig {
            applicationIdSuffix = if (isDemoRelease) ".demo" else ".evaluation"
            manifestPlaceholders["appLabel"] = if (isDemoRelease) {
                "Cercly Demo v0.1.0"
            } else {
                "Cercly Evaluación"
            }
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly"
        }
    } else {
        defaultConfig {
            manifestPlaceholders["appLabel"] = "Cercly"
            manifestPlaceholders["authCallbackScheme"] = "com.cercly.cercly"
        }
    }

    val releaseKeyPropertiesFile = rootProject.file("key.properties")
    val releaseTaskRequested = gradle.startParameter.taskNames.any {
        it.contains("release", ignoreCase = true)
    }
    val releaseSigningConfig = if (releaseKeyPropertiesFile.isFile) {
        val releaseKeyProperties = Properties().apply {
            releaseKeyPropertiesFile.inputStream().use { load(it) }
        }
        val requiredReleaseKeyProperties = listOf(
            "storeFile",
            "storePassword",
            "keyAlias",
            "keyPassword",
        )
        val missingReleaseKeyProperties = requiredReleaseKeyProperties.filter {
            releaseKeyProperties.getProperty(it).isNullOrBlank()
        }
        if (missingReleaseKeyProperties.isNotEmpty()) {
            throw GradleException(
                "Faltan propiedades de firma release en android/key.properties: " +
                    missingReleaseKeyProperties.joinToString(", "),
            )
        }
        signingConfigs.create("release") {
            storeFile = rootProject.file(releaseKeyProperties.getProperty("storeFile"))
            storePassword = releaseKeyProperties.getProperty("storePassword")
            keyAlias = releaseKeyProperties.getProperty("keyAlias")
            keyPassword = releaseKeyProperties.getProperty("keyPassword")
        }
    } else {
        if (releaseTaskRequested) {
            throw GradleException(
                "Falta android/key.properties. Configura la clave privada de carga antes de compilar release.",
            )
        }
        null
    }

    buildTypes {
        release {
            signingConfig = releaseSigningConfig
            if (isBillingRecognition || isBillingFunctional) {
                proguardFile("src/billingRecognition/billing-keep.pro")
            }
        }
    }
}

androidComponents {
    beforeVariants(selector().all()) { variante ->
        if ((isLocalAndroidQa || isBillingUsbQa) && variante.buildType != "debug") {
            variante.enable = false
        }
        if (isBillingRecognition) {
            variante.enable = variante.buildType == "release"
            variante.hostTests[HostTestBuilder.UNIT_TEST_TYPE]?.enable = variante.enable
        }
        if (isBillingFunctional && variante.buildType != "release") {
            variante.enable = false
        }
        if (isBillingLicenseQa && variante.buildType != (if (isBillingLicenseRelease) "release" else "debug")) {
            variante.enable = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget =
            org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    if (hasBillingQa) {
        add(if (isBillingLicenseRelease) "releaseImplementation" else "debugImplementation",
            "com.android.billingclient:billing:9.1.0")
    }
    if (isBillingRecognition || isBillingFunctional) {
        add("releaseImplementation", "com.android.billingclient:billing:9.1.0") {
            version { strictly("9.1.0") }
        }
    }
    testImplementation("junit:junit:4.13.2")
    implementation("com.google.android.gms:play-services-location:21.2.0")
    coreLibraryDesugaring(
        "com.android.tools:desugar_jdk_libs:2.1.4",
    )
}

if (isBillingRecognition || isBillingFunctional) {
    val uploadFingerprint = "f0498657b1f4c7b74c9f889f44b72a5760988fbd640a94d1d9a1e2f1c48566d5"
    val releaseSigner = android.buildTypes.getByName("release").signingConfig
    val tareaFirma = if (isBillingFunctional) "verificarFirmaBillingFuncional" else "verificarFirmaReconocimiento"
    val verifyUpload = tasks.register(tareaFirma) {
        doLast {
            val store = releaseSigner?.storeFile
            val password = releaseSigner?.storePassword
            val alias = releaseSigner?.keyAlias
            val matches = if (store != null && password != null && alias != null) {
                val chars = password.toCharArray()
                try {
                    val keystore = KeyStore.getInstance(store, chars)
                    val cert = keystore.getCertificate(alias)
                    keystore.isKeyEntry(alias) && cert != null &&
                        MessageDigest.getInstance("SHA-256").digest(cert.encoded)
                            .joinToString("") { "%02x".format(it) } == uploadFingerprint
                } catch (_: Exception) {
                    false
                } finally {
                    chars.fill('\u0000')
                }
            } else {
                false
            }
            if (!matches) {
                throw GradleException("El release de Billing requiere el certificado de carga Cercly Upload autorizado.")
            }
        }
    }
    tasks.configureEach {
        if (name in setOf("validateSigningRelease", "signReleaseBundle", "packageReleaseBundle", "packageRelease")) {
            dependsOn(verifyUpload)
        }
    }
}
