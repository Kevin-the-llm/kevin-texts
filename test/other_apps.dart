import 'package:kevin_shared_login/kevin_shared_login.dart';

/// Stands in for the other Kevin apps on the phone.
class FakeOtherApps implements SharedLogin {
  BorrowAnswer answer = const BorrowAnswer.signedOut();
  int waitingChanges = 0;

  /// What this app refused, one for each time that it asked.
  final refusedTokens = <String?>[];
  bool areSignedOut = false;

  /// The apps that give no answer to a sign-out.
  List<String> stillSignedIn = const [];

  /// Run before an answer or a sign-out: a test can act in between there.
  void Function(String? refusedToken)? beforeAnswer;
  Future<void> Function()? beforeSignOut;

  /// How this app answers the others.
  late LoginLender lender;

  @override
  Future<BorrowAnswer> borrow({String? refusedToken}) async {
    beforeAnswer?.call(refusedToken);
    refusedTokens.add(refusedToken);
    return answer;
  }

  @override
  Future<int> countOtherWaitingChanges() async => waitingChanges;

  @override
  Future<List<String>> signOutOthers() async {
    await beforeSignOut?.call();
    areSignedOut = true;
    return stillSignedIn;
  }

  @override
  Future<void> startLending(LoginLender lender) async => this.lender = lender;
}
