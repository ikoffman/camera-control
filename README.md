# שליטה דרך מצלמה

מצלמות של טלפון, טאבלט ולפטופ כעכבר, מקלדת ומסך טאץ' מרחוק. הכל חינמי ורץ מקומית.

## ניסויים
| תיקייה | מה זה | איך מפעילים |
|---|---|---|
| `experiments/01-air-mouse/` | סקריפט Python אחד: מצלמת הלפטופ מזיזה את העכבר | `python air_mouse.py` |
| `pc/` + `phone/` | **בלי להתקין כלום:** פותחים https://ikoffman.github.io/camera-control/pc/ במחשב, סורקים את הקוד בטלפון, והיד מול הטלפון מזיזה סמן בדף שבמחשב. החיבור ישיר בין הטלפון למחשב (WebRTC דרך שרת החיבור החינמי של PeerJS), צריך את אותה רשת Wi-Fi. לשליטה בכל המחשב ב-Windows: `tools/windows/camera-mouse.bat` (PowerShell בלבד, בלי התקנה, מקבל פקודות רק מהדף שלנו). גם `bridge.py` עובד | פותחים את הקישור |
| `experiments/02-browser-bridge/` | דף דפדפן + גשר. עובד עם מצלמת הלפטופ או עם טלפון/טאבלט ישן ב-Wi-Fi. שלושה מצבים: עכבר אוויר, מסך טאץ' מרחוק, שולחן עם כפתורים מצוירים | `start-laptop.bat` או `start-phone.bat` (פרטים ב-README שבתיקייה) |

## מסמכים
- `docs/research.html` – מחקר על מה שקיים
- [מפת אפשרויות ותוכנית](https://claude.ai/artifact/DyiKU6FVDf5SeJUf7SwjFs)

## ספריות שמגיעות עם הדף
`lib/peerjs-1.5.4.min.js` ו-`lib/qrcode-generator-1.4.4.js` (רישיון MIT). זיהוי הידיים (MediaPipe) נטען מ-jsdelivr.
