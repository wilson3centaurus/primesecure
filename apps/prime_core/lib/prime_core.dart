/// Shared building blocks for the Prime mobile apps (PrimeFind, PrimeAdmin, PrimeParent).
///
/// The rule every app follows: screens read from the encrypted copy on the phone
/// ([Vault]); the network only refreshes that copy ([SyncClock]) and drains the
/// [Outbox]. Opening an app never waits for, or fails on, the internet.
library;

export 'src/app_lock.dart';
export 'src/config.dart';
export 'src/connectivity.dart';
export 'src/ids.dart';
export 'src/outbox.dart';
export 'src/staff.dart';
export 'src/sync_banner.dart';
export 'src/sync_clock.dart';
export 'src/sync_runner.dart';
export 'src/theme.dart';
export 'src/vault.dart';
export 'src/directory/device_record.dart';
export 'src/directory/directory_sync.dart';
export 'src/directory/matching.dart';
export 'src/directory/staff_actions.dart';
export 'src/ui/brand.dart';
export 'src/updates/app_updater.dart';
export 'src/updates/update_banner.dart';
export 'src/ui/device_cards.dart';
export 'src/ui/device_widgets.dart';
export 'src/ui/outbox_tile.dart';
export 'src/ui/outbox_screen.dart';
export 'src/ui/staff_login_screen.dart';
