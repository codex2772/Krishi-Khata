import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../core/auth/session_controller.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/config/locale_controller.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../backup/ui/restore_screen.dart';
import '../../licences/ui/licence_list_screen.dart';
import '../../staff/ui/staff_list_screen.dart';

/// Runtime configuration, all of it read from / written to the `settings` table
/// (CLAUDE.md §8 — nothing here is hardcoded). Hosts the language toggle, the
/// GST scheme, the invoice prefix, the reminder template and the printer target.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.session});

  /// Null in a local-only build; the Sync section then explains why.
  final SessionController? session;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _invoicePrefix = TextEditingController();
  final _reminderTemplate = TextEditingController();
  final _printerName = TextEditingController();
  final _serialPort = TextEditingController();
  final _baudRate = TextEditingController();

  final _backupFolder = TextEditingController();
  final _fcoLicence = TextEditingController();
  final _storeGstin = TextEditingController();
  final _fcoTitle = TextEditingController();

  String _scheme = 'composition';
  String? _language; // null = follow system
  bool _backupOnExit = true;
  bool _fcoGroupByBatch = true;
  bool _fcoShowOpening = true;
  bool _fcoShowExpiry = true;
  bool _fcoShowSupplier = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  @override
  void dispose() {
    _invoicePrefix.dispose();
    _reminderTemplate.dispose();
    _printerName.dispose();
    _serialPort.dispose();
    _baudRate.dispose();
    _backupFolder.dispose();
    _fcoLicence.dispose();
    _storeGstin.dispose();
    _fcoTitle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Everything from the scope is captured BEFORE the first await; reaching
    // back through `context` afterwards is what the lint is about.
    final scope = AppScope.of(context);
    final config = scope.config;
    final db = scope.db;
    final storeId = scope.storeId;
    final scheme = await config.getString(ConfigKeys.gstScheme);
    final prefix = await config.getString(ConfigKeys.invoicePrefix);
    final template = await config.getString(ConfigKeys.reminderTemplate);
    final printer = await config.getString(ConfigKeys.printerName);
    final port = await config.getString(ConfigKeys.printerSerialPort);
    final baud = await config.getString(ConfigKeys.printerBaudRate);
    final language = await config.getString(ConfigKeys.language);
    final backupFolder = await config.getString(ConfigKeys.backupFolder);
    final onExit = await config.getBool(ConfigKeys.backupOnExit);
    final byBatch = await config.getBool(ConfigKeys.fcoGroupByBatch);
    final showOpening = await config.getBool(ConfigKeys.fcoShowOpening);
    final showExpiry = await config.getBool(ConfigKeys.fcoShowExpiry);
    final showSupplier = await config.getBool(ConfigKeys.fcoShowSupplier);
    final fcoTitle = await config.getString(ConfigKeys.fcoTitle);
    // The shop's own FCO licence and GSTIN live on `stores`, not settings.
    final store = await (db.select(db.stores)
          ..where((t) => t.id.equals(storeId)))
        .getSingleOrNull();
    if (!mounted) return;
    setState(() {
      _scheme = scheme == 'regular' ? 'regular' : 'composition';
      _invoicePrefix.text = prefix ?? '';
      _reminderTemplate.text = template ?? '';
      _printerName.text = printer ?? '';
      _serialPort.text = port ?? '';
      _baudRate.text = baud ?? '';
      _language = (language == 'en' || language == 'hi') ? language : null;
      _backupFolder.text = backupFolder ?? '';
      _backupOnExit = onExit ?? true;
      _fcoGroupByBatch = byBatch ?? true;
      _fcoShowOpening = showOpening ?? true;
      _fcoShowExpiry = showExpiry ?? true;
      _fcoShowSupplier = showSupplier ?? false;
      _fcoTitle.text = fcoTitle ?? '';
      _fcoLicence.text = store?.fcoLicense ?? '';
      _storeGstin.text = store?.gstin ?? '';
    });
  }

  static String _flag(bool v) => v ? '1' : '0';

  static String? _blankToNull(String v) {
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final config = scope.config;
    final db = scope.db;
    final storeId = scope.storeId;
    await config.setString(ConfigKeys.gstScheme, _scheme);
    await config.setString(
        ConfigKeys.invoicePrefix, _invoicePrefix.text.trim());
    await config.setString(
        ConfigKeys.reminderTemplate, _reminderTemplate.text.trim());
    await config.setString(ConfigKeys.printerName, _printerName.text.trim());
    await config.setString(
        ConfigKeys.printerSerialPort, _serialPort.text.trim());
    await config.setString(ConfigKeys.printerBaudRate, _baudRate.text.trim());
    await config.setString(ConfigKeys.backupFolder, _backupFolder.text.trim());
    await config.setString(ConfigKeys.backupOnExit, _flag(_backupOnExit));
    await config.setString(ConfigKeys.fcoGroupByBatch, _flag(_fcoGroupByBatch));
    await config.setString(ConfigKeys.fcoShowOpening, _flag(_fcoShowOpening));
    await config.setString(ConfigKeys.fcoShowExpiry, _flag(_fcoShowExpiry));
    await config.setString(ConfigKeys.fcoShowSupplier, _flag(_fcoShowSupplier));
    await config.setString(ConfigKeys.fcoTitle, _fcoTitle.text.trim());
    await (db.update(db.stores)..where((t) => t.id.equals(storeId)))
        .write(StoresCompanion(
      fcoLicense: Value(_blankToNull(_fcoLicence.text)),
      gstin: Value(_blankToNull(_storeGstin.text)),
      updatedAt: Value(nowIso()),
    ));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.settingsSaved)));
  }

  /// Language applies immediately — waiting for a Save button to change the UI
  /// language would be the wrong feel, and it is persisted either way.
  Future<void> _setLanguage(String? code) async {
    setState(() => _language = code);
    final controller = LocaleScope.maybeOf(context);
    if (controller != null) {
      await controller.setLanguage(code);
    } else {
      // No live locale scope (e.g. an isolated test): still persist the choice.
      await AppScope.of(context)
          .config
          .setString(ConfigKeys.language, code ?? '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final staffSession = AppScope.of(context).staffSession;

    // Settings stays reachable for everyone, because the language toggle lives
    // here and a biller who cannot read English needs it. Everything that
    // changes how the shop's money is computed is gated, and the same gates
    // exist server-side on `settings` (settings.manage in migration 0005).
    final canConfigure = staffSession.can(Perm.settingsManage);
    final canRestore = staffSession.can(Perm.backupRestore);
    final canManageStaff = staffSession.can(Perm.staffManage);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navSettings),
        actions: [
          if (canConfigure)
            TextButton(
              key: const Key('settings-save'),
              onPressed: _save,
              child: Text(l10n.kbdSave),
            ),
        ],
      ),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          _Section(title: l10n.settingsSectionLanguage),
          SegmentedButton<String>(
            key: const Key('settings-language'),
            segments: [
              ButtonSegment(
                value: '',
                label: Text(l10n.settingsLanguageSystem),
              ),
              ButtonSegment(
                value: 'en',
                label: Text(l10n.settingsLanguageEnglish),
              ),
              ButtonSegment(
                value: 'hi',
                label: Text(l10n.settingsLanguageHindi),
              ),
            ],
            selected: {_language ?? ''},
            onSelectionChanged: (s) =>
                _setLanguage(s.first.isEmpty ? null : s.first),
          ),
          if (canManageStaff) ...[
            _Section(title: l10n.staffSection),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('settings-open-staff'),
                icon: const Icon(Icons.badge_outlined, size: 18),
                label: Text(l10n.staffManageAction),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const StaffListScreen()),
                ),
              ),
            ),
          ],
          if (!canConfigure) ...[
            const SizedBox(height: AppDimens.l),
            Text(l10n.permissionDeniedGeneric,
                key: const Key('settings-read-only-note'),
                style: theme.textTheme.bodySmall),
          ],
          if (canConfigure) ...[
          _Section(title: l10n.settingsSectionBilling),
          SegmentedButton<String>(
            key: const Key('settings-scheme'),
            segments: [
              ButtonSegment(
                value: 'composition',
                label: Text(l10n.settingsSchemeComposition),
              ),
              ButtonSegment(
                value: 'regular',
                label: Text(l10n.settingsSchemeRegular),
              ),
            ],
            selected: {_scheme},
            onSelectionChanged: (s) => setState(() => _scheme = s.first),
          ),
          const SizedBox(height: AppDimens.s),
          Text(l10n.settingsGstSchemeNote, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('settings-invoice-prefix'),
            controller: _invoicePrefix,
            decoration: InputDecoration(labelText: l10n.settingsInvoicePrefix),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('settings-reminder-template'),
            controller: _reminderTemplate,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: l10n.settingsReminderTemplate,
              // Generated params are alphabetical: (amount, name).
              helperText: l10n.settingsReminderTemplateHint(
                  ReminderTokens.amount, ReminderTokens.name),
              helperMaxLines: 2,
            ),
          ),
          _Section(title: l10n.settingsSectionPrinting),
          TextField(
            key: const Key('settings-printer-name'),
            controller: _printerName,
            decoration: InputDecoration(
              labelText: l10n.settingsPrinterName,
              helperText: l10n.settingsPrinterNameHint,
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('settings-serial-port'),
            controller: _serialPort,
            decoration: InputDecoration(
              labelText: l10n.settingsSerialPort,
              helperText: l10n.settingsSerialPortHint,
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('settings-baud-rate'),
            controller: _baudRate,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.settingsBaudRate),
          ),
          _Section(title: l10n.settingsSectionBackup),
          TextField(
            key: const Key('settings-backup-folder'),
            controller: _backupFolder,
            decoration: InputDecoration(
              labelText: l10n.settingsBackupFolder,
              helperText: l10n.settingsBackupFolderHint,
              helperMaxLines: 3,
            ),
          ),
          SwitchListTile(
            key: const Key('settings-backup-on-exit'),
            contentPadding: EdgeInsets.zero,
            value: _backupOnExit,
            title: Text(l10n.settingsBackupOnExit,
                style: theme.textTheme.bodyMedium),
            onChanged: (v) => setState(() => _backupOnExit = v),
          ),
          _Section(title: l10n.storeDetailsSection),
          TextField(
            key: const Key('settings-fco-licence'),
            controller: _fcoLicence,
            decoration: InputDecoration(labelText: l10n.fieldFcoLicence),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('settings-store-gstin'),
            controller: _storeGstin,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: l10n.fieldStoreGstin),
          ),
          _Section(title: l10n.licencesSection),
          Text(l10n.licencesNote, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.s),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('settings-open-licences'),
              icon: const Icon(Icons.verified_outlined, size: 18),
              label: Text(l10n.openLicences),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const LicenceListScreen()),
              ),
            ),
          ),
          ],
          if (canRestore) ...[
            _Section(title: l10n.settingsSectionRestore),
            Text(l10n.settingsRestoreNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: AppDimens.s),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('settings-open-restore'),
                icon: const Icon(Icons.restore, size: 18),
                label: Text(l10n.restoreOpen),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RestoreScreen(session: widget.session),
                  ),
                ),
              ),
            ),
          ],
          if (canConfigure) ...[
          _Section(title: l10n.settingsSectionFco),
          Text(l10n.settingsFcoNote, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.s),
          SwitchListTile(
            key: const Key('settings-fco-batch'),
            contentPadding: EdgeInsets.zero,
            value: _fcoGroupByBatch,
            title: Text(l10n.settingsFcoGroupByBatch,
                style: theme.textTheme.bodyMedium),
            onChanged: (v) => setState(() => _fcoGroupByBatch = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _fcoShowOpening,
            title: Text(l10n.settingsFcoShowOpening,
                style: theme.textTheme.bodyMedium),
            onChanged: (v) => setState(() => _fcoShowOpening = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _fcoShowExpiry,
            title: Text(l10n.settingsFcoShowExpiry,
                style: theme.textTheme.bodyMedium),
            onChanged: (v) => setState(() => _fcoShowExpiry = v),
          ),
          SwitchListTile(
            key: const Key('settings-fco-supplier'),
            contentPadding: EdgeInsets.zero,
            value: _fcoShowSupplier,
            title: Text(l10n.settingsFcoShowSupplier,
                style: theme.textTheme.bodyMedium),
            onChanged: (v) => setState(() => _fcoShowSupplier = v),
          ),
          const SizedBox(height: AppDimens.s),
          TextField(
            key: const Key('settings-fco-title'),
            controller: _fcoTitle,
            decoration: InputDecoration(
              labelText: l10n.settingsFcoTitle,
              helperText: l10n.settingsFcoTitleHint,
              helperMaxLines: 2,
            ),
          ),
          ],
          _Section(title: l10n.settingsSectionSync),
          _SyncStatus(session: widget.session),
          const SizedBox(height: AppDimens.xl),
        ],
      ),
    );
  }
}

class _SyncStatus extends StatelessWidget {
  const _SyncStatus({this.session});
  final SessionController? session;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = session;

    if (s == null || !s.syncAvailable) {
      return Text(l10n.settingsSyncLocalOnly, style: theme.textTheme.bodySmall);
    }
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.isSignedIn
                ? l10n.settingsSyncSignedIn
                : l10n.settingsSyncSignedOut,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppDimens.s),
          if (s.isSignedIn)
            OutlinedButton(
              key: const Key('settings-sign-out'),
              onPressed: s.signOut,
              child: Text(l10n.signOut),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.xl, bottom: AppDimens.m),
      child: Text(
        title,
        style: theme.textTheme.titleSmall
            ?.copyWith(color: theme.colorScheme.primary),
      ),
    );
  }
}
