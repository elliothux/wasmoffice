///|
fn date_genitive_month(locale : Int32, month : Int32) -> String? {
  match locale & 0x3ff {
    0x15 =>
      Some(
        [
          "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca",
          "sierpnia", "września", "października", "listopada", "grudnia",
        ][month - 1],
      )
    0x19 =>
      Some(
        [
          "января", "февраля", "марта", "апреля", "мая",
          "июня", "июля", "августа", "сентября", "октября",
          "ноября", "декабря",
        ][month - 1],
      )
    _ => None
  }
}

///|
priv struct DateLanguage {
  months : ReadOnlyArray[String]
  short_months : ReadOnlyArray[String]
  weekdays : ReadOnlyArray[String]
  short_weekdays : ReadOnlyArray[String]
  am : String
  pm : String
}

///|
fn date_language(locale : Int32) -> DateLanguage? {
  guard locale < 0xf000 else { return None }
  match date_languages.get(locale) {
    Some(_) as exact => exact
    None => date_languages.get(locale & 0x3ff)
  }
}

///|
let date_languages : Map[Int32, DateLanguage] = {
  0x05: {
    months: [
      "leden", "únor", "březen", "duben", "květen", "červen", "červenec", "srpen",
      "září", "říjen", "listopad", "prosinec",
    ],
    short_months: [
      "led", "úno", "bře", "dub", "kvě", "čvn", "čvc", "srp", "zář", "říj",
      "lis", "pro",
    ],
    weekdays: [
      "neděle", "pondělí", "úterý", "středa", "čtvrtek", "pátek", "sobota",
    ],
    short_weekdays: ["ne", "po", "út", "st", "čt", "pá", "so"],
    am: "dop.",
    pm: "odp.",
  },
  0x06: {
    months: [
      "januar", "februar", "marts", "april", "maj", "juni", "juli", "august", "september",
      "oktober", "november", "december",
    ],
    short_months: [
      "jan", "feb", "mar", "apr", "maj", "jun", "jul", "aug", "sep", "okt", "nov",
      "dec",
    ],
    weekdays: [
      "søndag", "mandag", "tirsdag", "onsdag", "torsdag", "fredag", "lørdag",
    ],
    short_weekdays: ["sø", "ma", "ti", "on", "to", "fr", "lø"],
    am: "AM",
    pm: "PM",
  },
  0x07: {
    months: [
      "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September",
      "Oktober", "November", "Dezember",
    ],
    short_months: [
      "Jan", "Feb", "Mrz", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov",
      "Dez",
    ],
    weekdays: [
      "Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag",
    ],
    short_weekdays: ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"],
    am: "AM",
    pm: "PM",
  },
  0x08: {
    months: [
      "Ιανουάριος", "Φεβρουάριος", "Μάρτιος", "Απρίλιος",
      "Μάιος", "Ιούνιος", "Ιούλιος", "Αύγουστος", "Σεπτέμβριος",
      "Οκτώβριος", "Νοέμβριος", "Δεκέμβριος",
    ],
    short_months: [
      "Ιαν", "Φεβ", "Μαρ", "Απρ", "Μαϊ", "Ιουν", "Ιουλ", "Αυγ",
      "Σεπ", "Οκτ", "Νοε", "Δεκ",
    ],
    weekdays: [
      "Κυριακή", "Δευτέρα", "Τρίτη", "Τετάρτη", "Πέμπτη",
      "Παρασκευή", "Σάββατο",
    ],
    short_weekdays: [
      "Κυρ", "Δευ", "Τρι", "Τετ", "Πεμ", "Παρ", "Σαβ",
    ],
    am: "πμ",
    pm: "μμ",
  },
  0x0a: {
    months: [
      "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre",
      "octubre", "noviembre", "diciembre",
    ],
    short_months: [
      "ene.", "feb.", "mar.", "abr.", "may.", "jun.", "jul.", "ago.", "sep.", "oct.",
      "nov.", "dic.",
    ],
    weekdays: [
      "domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado",
    ],
    short_weekdays: ["do.", "lu.", "ma.", "mi.", "ju.", "vi.", "sá."],
    am: "AM",
    pm: "PM",
  },
  0x0c: {
    months: [
      "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août",
      "septembre", "octobre", "novembre", "décembre",
    ],
    short_months: [
      "janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.",
      "oct.", "nov.", "déc.",
    ],
    weekdays: [
      "dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi",
    ],
    short_weekdays: ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."],
    am: "AM",
    pm: "PM",
  },
  0x10: {
    months: [
      "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto",
      "settembre", "ottobre", "novembre", "dicembre",
    ],
    short_months: [
      "gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov",
      "dic",
    ],
    weekdays: [
      "domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato",
    ],
    short_weekdays: ["dom", "lun", "mar", "mer", "gio", "ven", "sab"],
    am: "AM",
    pm: "PM",
  },
  0x13: {
    months: [
      "januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus",
      "september", "oktober", "november", "december",
    ],
    short_months: [
      "jan", "feb", "mrt", "apr", "mei", "jun", "jul", "aug", "sep", "okt", "nov",
      "dec",
    ],
    weekdays: [
      "zondag", "maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag",
    ],
    short_weekdays: ["zo", "ma", "di", "wo", "do", "vr", "za"],
    am: "AM",
    pm: "PM",
  },
  0x15: {
    months: [
      "styczeń", "luty", "marzec", "kwiecień", "maj", "czerwiec", "lipiec", "sierpień",
      "wrzesień", "październik", "listopad", "grudzień",
    ],
    short_months: [
      "sty", "lut", "mar", "kwi", "maj", "cze", "lip", "sie", "wrz", "paź", "lis",
      "gru",
    ],
    weekdays: [
      "niedziela", "poniedziałek", "wtorek", "środa", "czwartek", "piątek", "sobota",
    ],
    short_weekdays: ["niedz.", "pon.", "wt.", "śr.", "czw.", "pt.", "sob."],
    am: "AM",
    pm: "PM",
  },
  0x16: {
    months: [
      "janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto",
      "setembro", "outubro", "novembro", "dezembro",
    ],
    short_months: [
      "jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov",
      "dez",
    ],
    weekdays: [
      "domingo", "segunda-feira", "terça-feira", "quarta-feira", "quinta-feira",
      "sexta-feira", "sábado",
    ],
    short_weekdays: ["dom", "seg", "ter", "qua", "qui", "sex", "sáb"],
    am: "AM",
    pm: "PM",
  },
  0x19: {
    months: [
      "январь", "февраль", "март", "апрель", "май", "июнь",
      "июль", "август", "сентябрь", "октябрь", "ноябрь",
      "декабрь",
    ],
    short_months: [
      "янв", "фев", "мар", "апр", "май", "июн", "июл", "авг",
      "сен", "окт", "ноя", "дек",
    ],
    weekdays: [
      "воскресенье", "понедельник", "вторник", "среда",
      "четверг", "пятница", "суббота",
    ],
    short_weekdays: ["вс", "пн", "вт", "ср", "чт", "пт", "сб"],
    am: "AM",
    pm: "PM",
  },
  0x1f: {
    months: [
      "Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos",
      "Eylül", "Ekim", "Kasım", "Aralık",
    ],
    short_months: [
      "Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas",
      "Ara",
    ],
    weekdays: [
      "Pazar", "Pazartesi", "Salı", "Çarşamba", "Perşembe", "Cuma", "Cumartesi",
    ],
    short_weekdays: ["Paz", "Pzt", "Sal", "Çar", "Per", "Cum", "Cmt"],
    am: "ÖÖ",
    pm: "ÖS",
  },
}
