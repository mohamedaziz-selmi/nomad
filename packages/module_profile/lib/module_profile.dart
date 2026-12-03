/// User module: the accounts on this phone and Me.
///
/// - [LocalAccounts] is the app's [AuthGateway] (SQLite, hashed passwords,
///   recovery codes, roles). Pass it to `NomadApp(auth: …)`.
/// - Me (`/me`, no tab): profile, password, recovery code, sign out, delete
///   account; admins also manage the people on this phone.
/// - Travelers & documents ([TravelersStore]): the people an account travels
///   as or for, their encrypted document wallet, and companions.
library;

import 'package:nomad_core/nomad_core.dart';

import 'src/accounts/local_accounts.dart';
import 'src/accounts/profile_tools.dart';
import 'src/me/me_home.dart';
import 'src/travelers/travelers_store.dart';

export 'src/accounts/accounts_remote.dart';
export 'src/accounts/local_accounts.dart';
export 'src/accounts/password_hasher.dart';
export 'src/accounts/profile_tools.dart';
export 'src/accounts/user_account.dart';
export 'src/travelers/document_consistency.dart';
export 'src/travelers/document_validation.dart';
export 'src/travelers/health_certificate.dart';
export 'src/travelers/profile_backup.dart';
export 'src/travelers/profile_cipher.dart';
export 'src/travelers/traveler_models.dart';
export 'src/travelers/travelers_screens.dart';
export 'src/travelers/travelers_store.dart';
export 'src/travelers/visa_scan.dart';

NomadModule profileModule({required LocalAccounts accounts, TravelersStore? travelers, SyncEngine? sync}) {
  // Document expiry alerts belong to whoever is signed in.
  travelers?.followSession(accounts.session);
  return NomadModule(
    id: 'profile',
    root: ModuleRoot(
      routePath: '/me',
      rootBuilder: (_) => MeHome(accounts: accounts, travelers: travelers, sync: sync),
    ),
    assistantTools: profileAssistantTools(accounts),
    eraseUserData: travelers?.eraseUserData,
  );
}
