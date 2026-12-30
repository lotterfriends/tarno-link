import 'package:material_ui/material_ui.dart';

/// Fehlt in den Material-Icons, siehe fonts/README.md.
const _poop = IconData(0xe000, fontFamily: 'TarnoIcons');

/// Symbole für Listen, Kategorien und Tagebücher: gespeicherter Name → Symbol
/// und Beschriftung. Namen nicht ändern, sie stehen in den Daten. Statt eines
/// Namens kann dort auch ein Emoji stehen, siehe [isEmoji].
const listIcons = <String, (IconData, String)>{
  'list': (Icons.checklist, 'Liste'),
  'folder': (Icons.folder_outlined, 'Ordner'),
  'cart': (Icons.shopping_cart_outlined, 'Einkaufswagen'),
  'basket': (Icons.shopping_basket_outlined, 'Einkaufskorb'),
  'bag': (Icons.shopping_bag_outlined, 'Einkaufstasche'),
  'store': (Icons.storefront_outlined, 'Geschäft'),
  'offer': (Icons.local_offer_outlined, 'Angebot'),
  'soap': (Icons.soap_outlined, 'Drogerie'),
  'pharmacy': (Icons.local_pharmacy_outlined, 'Apotheke'),
  'bakery': (Icons.bakery_dining_outlined, 'Bäckerei'),
  'drink': (Icons.local_drink_outlined, 'Getränke'),
  'food': (Icons.restaurant_outlined, 'Essen'),
  'burger': (Icons.lunch_dining_outlined, 'Burger'),
  'cake': (Icons.cake_outlined, 'Geburtstag'),
  'gift': (Icons.card_giftcard_outlined, 'Geschenke'),
  'home': (Icons.home_outlined, 'Zuhause'),
  'clean': (Icons.cleaning_services_outlined, 'Putzen'),
  'laundry': (Icons.local_laundry_service_outlined, 'Wäsche'),
  'garden': (Icons.yard_outlined, 'Garten'),
  'tools': (Icons.handyman_outlined, 'Baumarkt'),
  'furniture': (Icons.chair_outlined, 'Möbel'),
  'pets': (Icons.pets_outlined, 'Haustiere'),
  'car': (Icons.directions_car_outlined, 'Auto'),
  'bike': (Icons.pedal_bike_outlined, 'Fahrrad'),
  'travel': (Icons.luggage_outlined, 'Reise'),
  'beach': (Icons.beach_access_outlined, 'Urlaub'),
  'camping': (Icons.cabin_outlined, 'Ausflug'),
  'school': (Icons.school_outlined, 'Schule'),
  'backpack': (Icons.backpack_outlined, 'Schulranzen'),
  'book': (Icons.menu_book_outlined, 'Bücher'),
  'homework': (Icons.edit_note_outlined, 'Hausaufgaben'),
  'baby': (Icons.child_friendly_outlined, 'Baby'),
  'poop': (_poop, 'Kacke'),
  'toys': (Icons.toys_outlined, 'Spielzeug'),
  'clothes': (Icons.checkroom_outlined, 'Kleidung'),
  'sport': (Icons.sports_soccer_outlined, 'Sport'),
  'swim': (Icons.pool_outlined, 'Schwimmen'),
  'music': (Icons.music_note_outlined, 'Musik'),
  'paint': (Icons.palette_outlined, 'Basteln'),
  'movie': (Icons.movie_outlined, 'Filme'),
  'game': (Icons.sports_esports_outlined, 'Spiele'),
  'health': (Icons.medical_services_outlined, 'Gesundheit'),
  'diary': (Icons.auto_stories_outlined, 'Tagebuch'),
  'pain': (Icons.sick_outlined, 'Beschwerden'),
  'medicine': (Icons.medication_outlined, 'Medikamente'),
  'fever': (Icons.thermostat_outlined, 'Temperatur'),
  'weight': (Icons.monitor_weight_outlined, 'Gewicht'),
  'toilet': (Icons.wc_outlined, 'Toilette'),
  'sleep': (Icons.bedtime_outlined, 'Schlaf'),
  'mood': (Icons.mood_outlined, 'Stimmung'),
  'work': (Icons.work_outline, 'Arbeit'),
  'money': (Icons.savings_outlined, 'Geld'),
  'phone': (Icons.phone_outlined, 'Anrufen'),
  'idea': (Icons.lightbulb_outline, 'Ideen'),
  'star': (Icons.star_outline, 'Wichtig'),
  'heart': (Icons.favorite_outline, 'Lieblinge'),
};

/// Vorschläge in der Auswahl, eingeben lässt sich jedes Emoji.
const suggestedEmojis = [
  '🛒', '🍎', '🥦', '🥐', '🧀', '🥩', '🍕', '🍔', //
  '🍦', '🍪', '🎂', '☕', '🍷', '🧻', '🧴', '💊',
  '💩', '🍼', '👶', '👧', '👦', '👨‍👩‍👧‍👦', '❤️', '⭐',
  '🎁', '🎉', '🎄', '🎃', '🐣', '🐶', '🐱', '🦄',
  '🦖', '🧸', '🎨', '🎵', '⚽', '🏊', '🚲', '🚗',
  '✈️', '🏖️', '⛺', '🏠', '🧹', '🧺', '🔧', '🌱',
  '🎒', '📚', '✏️', '💡', '💰', '📦', '🩺', '🔥',
];

final _emoji = RegExp(
    // Gültig, die Prüfung kennt nur diese Unicode-Klassen nicht.
    // ignore: valid_regexps
    r'\p{Extended_Pictographic}|(?:\p{Regional_Indicator}){2}|^[0-9#*]\uFE0F?\u20E3$',
    unicode: true);

/// Ob [text] genau ein Emoji ist, auch zusammengesetzt wie 👨‍👩‍👧 oder 🇩🇪.
bool isEmoji(String text) =>
    text.characters.length == 1 && _emoji.hasMatch(text);

/// Symbol oder Emoji einer Liste oder Kategorie. Größe und Farbe kommen wie
/// bei [Icon] aus der Umgebung, Emojis behalten ihre eigenen Farben.
/// Unbekannte Namen, etwa aus neueren Versionen, zeigen das Listensymbol.
class ListIcon extends StatelessWidget {
  const ListIcon(this.name, {super.key, this.size, this.color});

  final String name;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final icon = listIcons[name]?.$1;
    if (icon != null || !isEmoji(name)) {
      return Icon(icon ?? Icons.checklist, size: size, color: color);
    }
    final box = size ?? IconTheme.of(context).size ?? 24;
    return SizedBox.square(
      dimension: box,
      // Bleibt auch dort klein, wo die Umgebung mehr Platz vorgibt, etwa als
      // prefixIcon eines Textfelds.
      child: Center(
        child: SizedBox.square(
          dimension: box,
          child: FittedBox(
            child: Text(name,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                    fontSize: box,
                    height: 1.2,
                    // Durchscheinende Schrift ließe auch das Emoji verblassen.
                    color: Theme.of(context).colorScheme.onSurface)),
          ),
        ),
      ),
    );
  }
}
