import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:qr/qr.dart';

import '../accounts.dart';
import '../app_state.dart';
import '../format.dart';
import '../passkeys.dart';
import '../sync/account_client.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import 'account_screens.dart';

/// Passwort, Passkeys und zweiter Faktor des eigenen Kontos.
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  late final Accounts _accounts = context.read<AppState>().accounts;
  late Future<Security> _security = _accounts.security();

  void _reload() => setState(() => _security = _accounts.security());

  Future<void> _open(Widget editor) async {
    await showEditor(context, editor);
    if (mounted) _reload();
  }

  Future<void> _removePasskey(String id, String name) async {
    if (!await confirmDelete(context,
        title: 'Passkey „$name“ entfernen?',
        text: 'Damit kannst du dich dann nicht mehr anmelden. Lösche ihn '
            'danach auch im Passwortmanager.')) {
      return;
    }
    try {
      await _accounts.removePasskey(id);
    } on AccountException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Anmeldung und Sicherheit')),
        body: Narrow(
          child: FutureBuilder(
            future: _security,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: EmptyHint(
                    icon: Icons.cloud_off_outlined,
                    text: '${snapshot.error}',
                    action: FilledButton.tonal(
                        onPressed: _reload,
                        child: const Text('Erneut versuchen')),
                  ),
                );
              }
              final s = snapshot.data;
              if (s == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: [
                  const SectionTitle('Passwort'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.password),
                      title: const Text('Passwort ändern'),
                      onTap: () => showEditor(context, const PasswordEditor()),
                    ),
                  ),
                  const SectionTitle('Passkeys'),
                  Card(
                    child: Column(children: [
                      for (final k in s.passkeys)
                        ListTile(
                          leading: const Icon(Icons.fingerprint),
                          title: Text(k.name),
                          subtitle: Text('Angelegt: '
                              '${formatDateShort(toWall(k.createdAt))}'),
                          trailing: IconButton(
                            tooltip: '${k.name} entfernen',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _removePasskey(k.id, k.name),
                          ),
                        ),
                      if (passkeysSupported)
                        ListTile(
                          leading: const Icon(Icons.add),
                          title: const Text('Passkey hinzufügen'),
                          subtitle: const Text('Anmelden per Fingerabdruck, '
                              'Gesicht oder Geräte-PIN, ohne Passwort'),
                          onTap: () => _open(const _PasskeyEditor()),
                        )
                      else
                        const ListTile(
                          leading: Icon(Icons.info_outline),
                          title: Text('Hier nicht verfügbar'),
                          subtitle: Text('Passkeys brauchen eine Verbindung '
                              'über HTTPS.'),
                        ),
                    ]),
                  ),
                  const SectionTitle('Bestätigung in zwei Schritten'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.phonelink_lock),
                      title: Text(s.totp ? 'Eingeschaltet' : 'Einschalten'),
                      subtitle: Text(s.totp
                          ? 'Noch ${s.recovery} Ersatzcodes. '
                              'Tippen zum Ausschalten.'
                          : 'Nach dem Passwort zusätzlich einen Code aus einer '
                              'Authenticator-App (TOTP) verlangen'),
                      onTap: () => _open(
                          s.totp ? const _TotpOff() : const _TotpSetup()),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
}

/// Führt [action] aus; liefert die Meldung für das Formular oder `null`.
Future<String?> _attempt(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } on AccountException catch (e) {
    return e.message;
  } on PasskeyCancelled {
    return 'Abgebrochen';
  }
}

class _PasskeyEditor extends StatefulWidget {
  const _PasskeyEditor();

  @override
  State<_PasskeyEditor> createState() => _PasskeyEditorState();
}

class _PasskeyEditorState extends State<_PasskeyEditor> {
  final _name = TextEditingController(text: 'Dieses Gerät');
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    final error = await _attempt(() => context
        .read<AppState>()
        .accounts
        .addPasskey(_password.text, name.isEmpty ? 'Passkey' : name));
    if (mounted) setState(() => _error = error);
    return error == null;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: 'Passkey hinzufügen',
        onSave: _save,
        children: [
          const Text('Gib dein Passwort ein. Danach fragt dich das Gerät nach '
              'Fingerabdruck, Gesicht oder PIN, manchmal zweimal.'),
          TextField(
            controller: _name,
            maxLength: 50,
            decoration: const InputDecoration(labelText: 'Bezeichnung'),
          ),
          PasswordField(
              controller: _password, label: 'Passwort', error: _error),
        ],
      );
}

class _TotpOff extends StatefulWidget {
  const _TotpOff();

  @override
  State<_TotpOff> createState() => _TotpOffState();
}

class _TotpOffState extends State<_TotpOff> {
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final error = await _attempt(() =>
        context.read<AppState>().accounts.disableTotp(_password.text));
    if (mounted) setState(() => _error = error);
    return error == null;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: 'Zweiter Schritt',
        onSave: _save,
        children: [
          const Text('Zum Anmelden genügt danach wieder das Passwort.'),
          PasswordField(
              controller: _password, label: 'Passwort', error: _error),
        ],
      );
}

class _TotpSetup extends StatefulWidget {
  const _TotpSetup();

  @override
  State<_TotpSetup> createState() => _TotpSetupState();
}

class _TotpSetupState extends State<_TotpSetup> {
  final _secret = () {
    final rnd = Random.secure();
    return List.generate(20, (_) => rnd.nextInt(256));
  }();
  final _password = TextEditingController();
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final state = context.read<AppState>();
    List<String>? recovery;
    final error = await _attempt(() async => recovery = await state.accounts
        .enableTotp(_password.text, _secret, _code.text.trim()));
    if (!mounted) return false;
    setState(() => _error = error);
    if (recovery == null) return false;
    await _showRecovery(recovery!);
    return true;
  }

  Future<void> _showRecovery(List<String> codes) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: const Text('Ersatzcodes'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Schreib dir diese Codes auf. Mit jedem kannst du '
                    'dich einmal anmelden, falls deine Authenticator-App weg '
                    'ist. Sie werden nur jetzt angezeigt.'),
                const SizedBox(height: 16),
                SelectableText(codes.join('\n'),
                    style: const TextStyle(fontFamily: 'monospace')),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: codes.join('\n'))),
                child: const Text('Kopieren')),
            FilledButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Aufgeschrieben')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final user = context.read<AppState>().sync.account?.user ?? '';
    final secret = base32(_secret);
    final link = Uri(
      scheme: 'otpauth',
      host: 'totp',
      path: '/Tarno Link:$user',
      query: 'secret=$secret&issuer=Tarno%20Link',
    ).toString();
    return EditorFrame(
      title: 'Zweiter Schritt',
      onSave: _save,
      children: [
        const Text('Scanne das Bild mit einer Authenticator-App oder gib dort '
            'den Schlüssel ein.'),
        Center(
          child: Semantics(
            label: 'QR-Code für die Authenticator-App',
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: CustomPaint(
                  size: const Size.square(200), painter: _QrPainter(link)),
            ),
          ),
        ),
        Row(children: [
          Expanded(
              child: SelectableText(secret,
                  style: const TextStyle(fontFamily: 'monospace'))),
          IconButton(
            tooltip: 'Schlüssel kopieren',
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: secret)),
          ),
        ]),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              labelText: 'Code aus der App', helperText: 'Sechs Ziffern'),
        ),
        PasswordField(
            controller: _password, label: 'Dein Passwort', error: _error),
      ],
    );
  }
}

/// Base32 nach RFC 4648, wie Authenticator-Apps es erwarten.
String base32(List<int> bytes) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final out = StringBuffer();
  var acc = 0, bits = 0;
  for (final b in bytes) {
    acc = (acc << 8) | b;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out.write(alphabet[(acc >> bits) & 31]);
    }
    acc &= (1 << bits) - 1;
  }
  if (bits > 0) out.write(alphabet[(acc << (5 - bits)) & 31]);
  return out.toString();
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.text)
      : _image = QrImage(QrCode.fromData(
            data: text, errorCorrectLevel: QrErrorCorrectLevel.M));

  final String text;
  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    final n = _image.moduleCount;
    final cell = size.width / n;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < n; row++) {
      for (var col = 0; col < n; col++) {
        if (_image.isDark(row, col)) {
          canvas.drawRect(
              Rect.fromLTWH(col * cell, row * cell, cell, cell), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.text != text;
}

/// Passwort des eigenen Kontos ändern.
class PasswordEditor extends StatefulWidget {
  const PasswordEditor({super.key});

  @override
  State<PasswordEditor> createState() => _PasswordEditorState();
}

class _PasswordEditorState extends State<PasswordEditor> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  String? _currentError;
  String? _nextError;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    setState(() {
      _currentError =
          _current.text.isEmpty ? 'Bitte das Passwort eingeben' : null;
      _nextError = passwordError(_next.text);
    });
    if (_currentError != null || _nextError != null) return false;
    try {
      await context
          .read<AppState>()
          .accounts
          .changePassword(_current.text, _next.text);
      return true;
    } on AccountException catch (e) {
      if (mounted) setState(() => _currentError = e.message);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: 'Passwort ändern',
        onSave: _save,
        children: [
          PasswordField(
              controller: _current,
              label: 'Bisheriges Passwort',
              error: _currentError),
          PasswordField(
              controller: _next,
              label: 'Neues Passwort',
              isNew: true,
              error: _nextError),
          const Text('Deine anderen Geräte werden abgemeldet und brauchen '
              'dann das neue Passwort.'),
        ],
      );
}
