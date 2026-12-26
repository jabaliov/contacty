import Foundation

/// The tool speaks the language of the app, or the one in CONTACTY_LANG (en or ar).
let arabic: Bool = {
    if let asked = ProcessInfo.processInfo.environment["CONTACTY_LANG"] { return asked.hasPrefix("ar") }
    if let app = Client.language { return app == "ar" }
    return Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
}()

func tr(_ english: String, _ arabicText: String) -> String { arabic ? arabicText : english }

let help = arabic ? """
contacty: إدارة جهات الاتصال من سطر الأوامر

  contacty overview                              ملخص الحسابات والمجموعات والمشاكل
  contacty search أحمد --company "شركة النخيل"      بحث (--city --region --country --phone-code --prefix --suffix --job --department
                                                 --group --account --filter --ungrouped --limit --offset)
  contacty show ID… [--note]                     كل معلومات البطاقة
  contacty add --given سارة --phone 0550000002 --company "…" [--account iCloud]
  contacty edit ID… --company "…" --add-phone … --remove-phone … --replace-phone قديم=جديد
                    --add-group … --remove-group … --append-note "…"
  contacty delete ID… [--yes]
  contacty merge ID ID… [--keep ID] [--given … --family …] [--yes]

  contacty poster ID --save ملصق.jpg              حفظ الملصق صورة
  contacty poster ID… --image صورة.jpg [--zoom 1.5 --x 0.5 --y 0.4]  |  --use-photo  |  --restore  |  --remove [--yes]
  contacty poster ID… --info [--with-note]        يكتب على الملصق ما لا يظهر وقت الاتصال
  contacty photo ID --save صورة.jpg               حفظ الصورة الدائرية (لتغييرها: edit ID --photo)

  contacty companies [بحث]
  contacty rename-company "القديم" "الجديد"
  contacty values prefix|suffix|company|job|department|city|region|country|phone_code|email_domain|phone_beginning
  contacty rename-value job "مهندس." "مهندس"         يغيّرها في كل البطاقات ("" يزيلها)
  contacty company-by-email @example.edu --company "جامعة المثال" [--keep-existing] [--yes]
  contacty phone-beginning 05 00966 --to +966 [--yes]

  contacty group-add "اسم" [ID…]  |  group-rename "قديم" "جديد"  |  group-delete "اسم" [--yes]
  contacty value-to-group company "شركة النخيل" [--group "اسم آخر"]
  contacty group-to-value "المجموعة" city [--value "…"] [--keep-existing] [--delete-group] [--yes]

  contacty issues [النوع]                         المشاكل المكتشفة
  contacty fix strayPhone|repeated|phoneFormat|spaces|badEmail [ID…]
  contacty unify-numbers ID… | --all              أرقام الجوال السعودية بصيغة ‎+966

  contacty changes [--limit N]                   التغييرات التي يمكن التراجع عنها
  contacty undo [--yes]  |  redo [--yes]         التراجع عن آخر تغيير، أو إعادته

  contacty mcp                                   خادم MCP للمساعدات الذكية
  contacty tools                                 أدوات MCP ومدخلاتها
  contacty call TOOL '{"json":…}'                أي أداة مباشرة، أو - للقراءة من الإدخال
  contacty version

حقول add و edit: --given --middle --family --prefix --suffix --nickname --previous-family
  --phonetic-given --phonetic-middle --phonetic-family --phonetic-company --company --department --job-title
  --birthday YYYY-MM-DD --hijri-birthday YYYY-MM-DD --is-company yes|no --photo صورة.jpg ("" يزيلها) --note --append-note
  ولكل قائمة (phone email url related social messaging date):
  --add-X قيمة  --remove-X قيمة  --replace-X قديم=جديد  --relabel-X القيمة=التسمية
  العناوين وكل شيء آخر: contacty call update_contacts '{…}'
أضف --json لأي أمر ليظهر الناتج بصيغة JSON.
""" : """
contacty: manage your contacts from the command line

  contacty overview                              accounts, groups and issues at a glance
  contacty search daniel --company "Palm Studio"  find cards (--city --region --country --phone-code --prefix --suffix --job --department
                                                 --group --account --filter --ungrouped --limit --offset)
  contacty show ID… [--note]                     everything on the card
  contacty add --given Sarah --phone "+1 202 555 0102" --company "…" [--account iCloud]
  contacty edit ID… --company "…" --add-phone … --remove-phone … --replace-phone OLD=NEW
                    --add-group … --remove-group … --append-note "…"
  contacty delete ID… [--yes]
  contacty merge ID ID… [--keep ID] [--given … --family …] [--yes]

  contacty poster ID --save poster.jpg           save the poster as a picture
  contacty poster ID… --image picture.jpg [--zoom 1.5 --x 0.5 --y 0.4]  |  --use-photo  |  --restore  |  --remove [--yes]
  contacty poster ID… --info [--with-note]       write on the poster what a call does not show
  contacty photo ID --save photo.jpg             save the round photo (to change it: edit ID --photo)

  contacty companies [TEXT]
  contacty rename-company OLD NEW
  contacty values prefix|suffix|company|job|department|city|region|country|phone_code|email_domain|phone_beginning
  contacty rename-value job "Eng." "Engineer"    on every card that has it ("" removes it)
  contacty company-by-email @example.edu --company "Example University" [--keep-existing] [--yes]
  contacty phone-beginning 05 00966 --to +966 [--yes]

  contacty group-add NAME [ID…]  |  group-rename OLD NEW  |  group-delete NAME [--yes]
  contacty value-to-group company "Palm Studio" [--group "Another Name"]
  contacty group-to-value GROUP city [--value "…"] [--keep-existing] [--delete-group] [--yes]

  contacty issues [KIND]                         what looks wrong
  contacty fix strayPhone|repeated|phoneFormat|spaces|badEmail [ID…]
  contacty unify-numbers ID… | --all             Saudi mobile numbers in the +966 form

  contacty changes [--limit N]                   Changes that can be undone
  contacty undo [--yes]  |  redo [--yes]         Take back the last change, or repeat it

  contacty mcp                                   MCP server for AI assistants
  contacty tools                                 the MCP tools and what they take
  contacty call TOOL '{"json":…}'                any tool directly, or - to read from standard input
  contacty version

Fields for add and edit: --given --middle --family --prefix --suffix --nickname --previous-family
  --phonetic-given --phonetic-middle --phonetic-family --phonetic-company --company --department --job-title
  --birthday YYYY-MM-DD --hijri-birthday YYYY-MM-DD --is-company yes|no --photo picture.jpg ("" removes it) --note --append-note
  For each list (phone email url related social messaging date):
  --add-X VALUE  --remove-X VALUE  --replace-X OLD=NEW  --relabel-X VALUE=LABEL
  Addresses and everything else: contacty call update_contacts '{…}'
Add --json to any command to get JSON.
"""
