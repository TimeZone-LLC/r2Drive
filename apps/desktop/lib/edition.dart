// The Store package is built and signed separately from the Finder edition.
const macStore = bool.fromEnvironment('R2DRIVE_MAC_STORE');
const storeBundleId = 'art.arcane.r2drive';
const vaultLabel = macStore ? '$storeBundleId.v1' : 'io.timezonellc.r2drive.v1';
