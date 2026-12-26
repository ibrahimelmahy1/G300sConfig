# G300s Config
![G300s Config](Screenshot.png)

برنامج لنظام macOS يضبط ماوس Logitech G300s: الأزرار، الإضاءة، DPI، وسرعة الاستجابة. يحفظ الإعدادات داخل ذاكرة الماوس.
الواجهة بالعربية والإنجليزية، بوضع ليلي ونهاري.

A macOS app that configures the onboard memory of the Logitech G300s. Not affiliated with Logitech.

## المتطلبات
- macOS 14 أو أحدث، على Apple Silicon أو Intel.
- أدوات Apple: `xcode-select --install`

## التثبيت
```bash
git clone https://github.com/<ibrahimelmahy1>/G300sConfig.git
cd G300sConfig
./build.sh
mv G300sConfig.app /Applications/
open /Applications/G300sConfig.app
```
`build.sh` يبني لمعالج جهازك تلقائياً. لبناء نسخة Intel من جهاز Apple Silicon: `./build.sh x86_64` (الناتج `G300sConfig-x86_64.app`).

## صلاحية Input Monitoring
أول مرة: System Settings ثم Privacy & Security ثم Input Monitoring، وفعّل `G300sConfig`، ثم أعد فتح البرنامج.
بعد إعادة البناء قد تحتاج: `tccutil reset ListenEvent local.g300s.config`

## النسخ الاحتياطية
تُحفظ في `~/g300s_backups` (آخر ٥ نسخ، والأقدم يذهب إلى سلة المحذوفات). الاستعادة من: الإعدادات ثم استعادة نسخة احتياطية.

## الإضاءة المتغيرة
تعمل طالما البرنامج مفتوح، وتكتب اللون في ذاكرة الماوس عند كل تغيير.

## تحذير
البرنامج يكتب في ذاكرة الماوس. استخدمه على مسؤوليتك. يدعم G300s فقط (`046d:c246`).

## Credits
معلومات بروتوكول الماوس من:
- [ratslap](https://github.com/krayon/ratslap) للمطور [krayon](https://github.com/krayon) (GPL-2.0)
- [libratbag](https://github.com/libratbag/libratbag) من فريق libratbag (MIT)

## License
MIT
