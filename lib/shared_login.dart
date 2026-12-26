// Lends this app's Kevin login to the other Kevin apps on the phone
// (kevin-shared-login). HomeKevin borrows a login from them.
import 'package:kevin_shared_login/kevin_shared_login.dart';

import 'kevin.dart';
import 'server_ca.dart';

/// Answers the other Kevin apps from now on.
Future<void> startLendingLogin(SharedLogin otherApps, HomeKevin kevin) {
  final lender = LoginLender(
    lend: (refusedToken) async {
      // Another engine can have changed what the app trusts since the start.
      final cas = await const ServerCaChannel().load();
      return kevin.lend(refusedToken, trustsPhoneCas: cas.phoneCas);
    },
    // Texts go out through the phone, so nothing waits for the Kevin login.
    countWaitingChanges: () async => 0,
    signOut: kevin.signOutHere,
  );
  return otherApps.startLending(lender);
}
