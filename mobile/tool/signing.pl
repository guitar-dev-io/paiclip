# ต่อกุญแจเซ็นแอปเข้ากับ build.gradle.kts ที่ flutter create สร้างให้ (รันซ้ำได้)
undef $/;
$_ = <>;
unless (/PaiClip signing/) {
    s/\A/import java.util.Properties\n\n/;
    s|^    buildTypes \{|    // PaiClip signing: ใช้ android/key.properties ถ้ามี ไม่มีจะใช้กุญแจ debug
    val keyFile = rootProject.file("key.properties")
    if (keyFile.exists()) {
        val key = Properties().apply { keyFile.inputStream().use { load(it) } }
        signingConfigs.create("upload") {
            storeFile = rootProject.file(key.getProperty("storeFile"))
            storePassword = key.getProperty("storePassword")
            keyAlias = key.getProperty("keyAlias")
            keyPassword = key.getProperty("keyPassword")
        }
    }

    buildTypes {|m or die "ไม่พบ buildTypes ใน build.gradle.kts\n";
    s/signingConfigs\.getByName\("debug"\)/signingConfigs.findByName("upload") ?: signingConfigs.getByName("debug")/ or die "ไม่พบ signingConfig ใน build.gradle.kts\n";
}
print;
