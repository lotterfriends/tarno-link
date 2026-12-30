import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../accounts.dart';
import '../app_state.dart';
import '../passkeys.dart';
import '../sync/account_client.dart';
import '../sync/hosting_server.dart';
import '../sync/sync_crypto.dart';
import '../sync/sync_protocol.dart';
import '../sync/sync_service.dart';
import '../widgets/account_tiles.dart';
import '../widgets/common.dart';

Future<void> openScreen(BuildContext context, Widget screen) => Navigator.push(
    context, MaterialPageRoute<void>(builder: (_) => screen));

/// Erste Seite ohne Anmeldung: anmelden, Familie gründen oder beitreten.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, this.invite});

  /// Einladungslink, mit dem die Webapp geöffnet wurde.
  final String? invite;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.invite != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => openScreen(context,
          AccountForm(AccountFormMode.join, invite: widget.invite)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    void open(AccountFormMode mode) => openScreen(context, AccountForm(mode));
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.family_restroom,
                    size: 64, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('Tarno Link',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w500)),
                const SizedBox(height: 8),
                const Text('Kalender, Listen und Notizen für die Familie',
                    textAlign: TextAlign.center),
                if (state.sync.notice case final notice?) ...[
                  const SizedBox(height: 16),
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(notice))),
                ],
                const SizedBox(height: 32),
                FilledButton(
                    onPressed: () => open(AccountFormMode.login),
                    child: const Text('Anmelden')),
                const SizedBox(height: 12),
                // Ein Sync von vor den Konten darf noch zur Familie werden.
                if (!newFamiliesClosed || state.sync.enabled) ...[
                  FilledButton.tonal(
                      onPressed: () => open(AccountFormMode.create),
                      child: const Text('Neue Familie anlegen')),
                  const SizedBox(height: 12),
                ],
                FilledButton.tonal(
                    onPressed: () => open(AccountFormMode.join),
                    child: const Text('Einladung annehmen')),
                if (!state.unlocked) ...[
                  const SizedBox(height: 24),
                  TextButton(
                      onPressed: state.useWithoutAccount,
                      child: const Text('Ohne Konto auf diesem Gerät nutzen')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum AccountFormMode {
  login('Anmelden', 'Anmelden'),
  create('Neue Familie', 'Familie anlegen'),
  join('Einladung annehmen', 'Familie beitreten');

  const AccountFormMode(this.title, this.action);
  final String title;
  final String action;
}

/// Anmelden bzw. Konto anlegen.
class AccountForm extends StatefulWidget {
  const AccountForm(this.mode, {super.key, this.invite});

  final AccountFormMode mode;
  final String? invite;

  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  late final SyncService _sync = context.read<AppState>().sync;
  late final _invite = TextEditingController(text: widget.invite);
  late final _url = TextEditingController(
      text: _sync.url ?? SyncService.suggestedUrl);
  late final _key = TextEditingController(
      text: _sync.serverKey == null ? '' : ServerKey.format(_sync.serverKey!));
  final _name = TextEditingController();
  late final _user = TextEditingController(text: _sync.account?.user);
  final _password = TextEditingController();
  final _code = TextEditingController();

  /// Das Konto verlangt den Code des zweiten Faktors.
  bool _needsCode = false;
  late bool _showServer = _url.text.isEmpty || _key.text.isNotEmpty;

  String? _inviteError, _urlError, _keyError, _nameError, _userError;
  String? _passwordError;
  String? _error;
  bool _busy = false;

  bool get _login => widget.mode == AccountFormMode.login;
  bool get _join => widget.mode == AccountFormMode.join;

  @override
  void dispose() {
    for (final c in [_invite, _url, _key, _name, _user, _password, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  static String? _checkUrl(String url) {
    if (url.isEmpty) return 'Bitte die Adresse des Servers angeben';
    try {
      final u = SyncService.wsUri(url);
      if (u.host.isNotEmpty && (u.scheme == 'ws' || u.scheme == 'wss')) {
        return null;
      }
    } on FormatException {
      // Meldung unten.
    }
    return 'Ungültige Adresse';
  }

  Future<void> _submit() async {
    if (_busy) return;
    final invite = _join ? parseInvite(_invite.text) : null;
    // Im Link steht auch, welcher Server gemeint ist.
    if (invite?.url case final url?) _url.text = url;
    final url = _url.text.trim();
    final user = _user.text.trim().toLowerCase();
    final name = _name.text.trim();
    final password = _password.text;
    final keyText = _key.text.trim();
    final key = keyText.isEmpty ? null : ServerKey.normalize(keyText);
    setState(() {
      _error = null;
      _inviteError =
          _join && invite == null ? 'Das ist keine gültige Einladung' : null;
      _urlError = _checkUrl(url);
      _keyError = keyText.isNotEmpty && key == null
          ? 'Der Server-Schlüssel hat ${ServerKey.textLength} Zeichen'
          : null;
      _nameError =
          !_login && name.isEmpty ? 'Bitte deinen Namen eingeben' : null;
      _userError = userError(user);
      _passwordError = _login
          ? (password.isEmpty ? 'Bitte das Passwort eingeben' : null)
          : passwordError(password);
      if (_urlError != null || _keyError != null) _showServer = true;
    });
    if ([
      _inviteError,
      _urlError,
      _keyError,
      _nameError,
      _userError,
      _passwordError
    ].any((e) => e != null)) {
      return;
    }
    final accounts = context.read<AppState>().accounts;
    final server = (url: url, key: key);
    await _enter(() async {
      // Das Ableiten der Schlüssel hält im Browser kurz alles an: vorher noch
      // zeigen, dass etwas passiert.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_login) {
        await accounts.login(
            server: server,
            user: user,
            password: password,
            totp: _needsCode ? _code.text.trim() : null,
            confirmDiscard: _confirmDiscard);
      } else {
        await accounts.register(
            server: server,
            user: user,
            password: password,
            name: name,
            invite: invite?.code,
            confirmDiscard: _confirmDiscard);
      }
    });
  }

  Future<bool> _confirmDiscard() async =>
      mounted &&
      await confirm(context,
          title: 'Listen, Tagebücher und Notizen entfernen?',
          text: 'Auf diesem Gerät liegen Listen, Tagebücher oder Notizen, '
              'die das andere Konto nicht sehen darf. Wenn du fortfährst, werden sie hier entfernt. Was '
              'nur auf diesem Gerät ist oder zu einem gelöschten Konto '
              'gehört, ist dann verloren. Sind es deine, mach sie vorher in '
              'der App für alle sichtbar.',
          action: 'Entfernen und fortfahren');

  Future<void> _passkey() async {
    if (_busy) return;
    final url = _url.text.trim();
    final keyText = _key.text.trim();
    setState(() {
      _error = null;
      _urlError = _checkUrl(url);
      if (_urlError != null) _showServer = true;
    });
    if (_urlError != null) return;
    final accounts = context.read<AppState>().accounts;
    await _enter(() => accounts.loginWithPasskey((
          url: url,
          key: keyText.isEmpty ? null : ServerKey.normalize(keyText)
        ), confirmDiscard: _confirmDiscard));
  }

  /// Führt die Anmeldung [action] aus und kehrt danach zur App zurück.
  Future<void> _enter(Future<void> Function() action) async {
    setState(() => _busy = true);
    final state = context.read<AppState>();
    final navigator = Navigator.of(context);
    try {
      await action();
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          switch (e) {
            case PasskeyCancelled():
              break;
            case AccountException(code: SyncErrorCode.totpRequired)
                when !_needsCode:
              _needsCode = true;
            case AccountException():
              _error = e.message;
            default:
              debugPrint('Anmeldung fehlgeschlagen: $e');
              _error = 'Das hat nicht geklappt. Bitte versuch es noch einmal.';
          }
        });
      }
      return;
    }
    navigator.popUntil((r) => r.isFirst);
    if (!state.notify && !state.notifyEvents && navigator.mounted) {
      await _askNotify(navigator.context);
    }
  }

  static Future<void> _askNotify(BuildContext context) async {
    final on = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Benachrichtigungen einschalten?'),
        content: const Text('Dieses Gerät meldet sich dann, wenn jemand aus '
            'der Familie etwas abhakt oder einen Termin einträgt. Beides '
            'lässt sich jederzeit in den Einstellungen ändern.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Nein')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Einschalten')),
        ],
      ),
    );
    if (on == true && context.mounted) {
      await switchNotify(context, checked: true, events: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const gap = SizedBox(height: 16);
    return Scaffold(
      appBar: AppBar(title: Text(widget.mode.title)),
      body: Narrow(
        width: 480,
        child: AutofillGroup(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_join) ...[
                TextField(
                  controller: _invite,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Einladungslink oder Code',
                    helperText: 'Bekommst du von jemandem aus der Familie '
                        'unter Einstellungen, Familienmitglieder, Einladen.',
                    helperMaxLines: 3,
                    errorText: _inviteError,
                  ),
                ),
                gap,
              ],
              if (!_login) ...[
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.givenName],
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Dein Name',
                    helperText: 'So sehen dich die anderen, z. B. „Anna“ '
                        'oder „Papa“',
                    helperMaxLines: 2,
                    errorText: _nameError,
                  ),
                ),
                gap,
              ],
              TextField(
                controller: _user,
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Benutzername',
                  helperText: _login ? null : 'Zum Anmelden, z. B. anna.muster',
                  errorText: _userError,
                  errorMaxLines: 3,
                ),
              ),
              gap,
              PasswordField(
                controller: _password,
                label: 'Passwort',
                isNew: !_login,
                error: _passwordError,
                onSubmitted: _submit,
              ),
              if (_needsCode) ...[
                gap,
                TextField(
                  controller: _code,
                  autofocus: true,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Code',
                    helperText: 'Aus deiner Authenticator-App oder einer '
                        'deiner Ersatzcodes',
                    helperMaxLines: 2,
                  ),
                ),
              ],
              if (!_login) ...[
                const SizedBox(height: 8),
                Text(
                  'Mit dem Passwort sind eure Daten verschlüsselt. Es lässt '
                  'sich nicht zurücksetzen, also bewahre es gut auf.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              gap,
              if (_showServer) ...[
                TextField(
                  controller: _url,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: 'Server',
                    hintText: 'z. B. familie.example.org',
                    errorText: _urlError,
                  ),
                ),
                gap,
                TextField(
                  controller: _key,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'Server-Schlüssel (optional)',
                    helperText: 'Nur nötig, wenn der Betreiber einen vergibt',
                    helperMaxLines: 2,
                    errorText: _keyError,
                    errorMaxLines: 3,
                  ),
                ),
                gap,
              ] else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                      onPressed: () => setState(() => _showServer = true),
                      child: const Text('Server ändern')),
                ),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      style: TextStyle(color: theme.colorScheme.error)),
                ),
                gap,
              ],
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Einen Moment …' : widget.mode.action),
              ),
              if (_login && passkeysSupported) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _passkey,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Mit Passkey anmelden'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String? passwordError(String password) => password.length < minPasswordLength
    ? 'Mindestens $minPasswordLength Zeichen'
    : null;

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.isNew = false,
    this.error,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final bool isNew;
  final String? error;
  final VoidCallback? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        obscureText: !_visible,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: [
          widget.isNew ? AutofillHints.newPassword : AutofillHints.password
        ],
        onSubmitted: (_) => widget.onSubmitted?.call(),
        decoration: InputDecoration(
          labelText: widget.label,
          helperText:
              widget.isNew ? 'Mindestens $minPasswordLength Zeichen' : null,
          errorText: widget.error,
          suffixIcon: IconButton(
            tooltip: _visible ? 'Passwort verbergen' : 'Passwort zeigen',
            icon: Icon(_visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
            onPressed: () => setState(() => _visible = !_visible),
          ),
        ),
      );
}
