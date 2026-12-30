# نقل الوسائط — تطبيق التليفون

Flutter. بيبعت الصور والفيديوهات للكمبيوتر على نفس الشبكة، وبيستقبل الملفات المشاركة من الجاليري.

## الشكل

- `lib/main.dart` — التطبيق، واستقبال الملفات المشاركة.
- `lib/screens/home_screen.dart` — الشاشة الأولى: متصل بالكمبيوتر + ذبائح/آبار.
- `lib/screens/picker_screen.dart` — اختيار الملفات من الجاليري (صور وفيديو، تحديد متعدد).
- `lib/screens/dhabaih_screen.dart` — وضع ذبائح.
- `lib/screens/abaar_screen.dart` — وضع آبار، رقم البئر بيتكتب وقت الإرسال.
- `lib/core/protocol.dart` — عميل النقل (نفس `PROTOCOL.md` في أصل المشروع).
- `lib/core/discovery.dart` — العثور على الكمبيوتر.
- `lib/core/sync_service.dart` — الطابور وإعادة المحاولة.
- `lib/theme.dart` — ألوان برنامج الذبائح وخط Cairo.

## أول تشغيل للمشروع

المشروع فيه `lib/` و`pubspec.yaml` وملف `AndroidManifest.xml` الجاهز. لو لسه مفيش مجلد `android/` كامل:

```
cd phone
flutter create --platforms=android --org com.iomais --project-name media_sender .
```

بعدها استبدل `android/app/src/main/AndroidManifest.xml` بالملف اللي هنا (فيه تسجيل التطبيق في قائمة المشاركة)، وبعدين:

```
flutter pub get
flutter build apk --release
```

## ملاحظات

- الملفات اللي بتيجي من المشاركة بتتقرأ من مسارها المؤقت اللي أندرويد بيديه للتطبيق، مش محتاجين إذن تخزين.
- «تم النقل» بيتعلّم بس لما الكمبيوتر يرد إن الملف كامل. «حذف المنقول» بيمسح المتعلّم بس، ولما هو يدوس.
- رقم البئر بيتكتب لكل دفعة، فممكن يبعت لبئر ويغيّر الرقم ويبعت لبئر تاني في نفس اليوم.
