import { execFileSync } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const directory = await mkdtemp(join(tmpdir(), "spotter-app-check-"));
const shared = ["ios/SpotterHealth/HeartPayload.swift", "ios/SpotterHealth/BridgeClient.swift"];
const checks = [
  ["navigation", ["ios/SpotterHealth/AppConfiguration.swift", "ios/Tests/AppPolicySmoke.swift"]],
  ["health-binding", [...shared, "ios/Tests/HealthAccountGateSmoke.swift"]],
  ["account-session", [...shared, "ios/SpotterHealth/AppSession.swift", "ios/Tests/AppSessionSmoke.swift"]],
  ["native-workout", ["ios/SpotterHealth/NativeWorkoutModels.swift", "ios/Tests/NativeWorkoutSmoke.swift"]],
  ["training-widget", ["ios/SpotterWidgetShared/SpotterWidgetSnapshot.swift", "ios/Tests/SpotterWidgetSnapshotSmoke.swift"]],
  ["native-program", ["ios/SpotterHealth/NativeWorkoutModels.swift", "ios/SpotterHealth/NativeProgramModel.swift", "ios/Tests/NativeProgramSmoke.swift"]],
  ["official-templates", ["ios/SpotterHealth/NativeWorkoutModels.swift", "ios/SpotterHealth/NativeProgramModel.swift",
    "ios/SpotterHealth/NativeOfficialTemplateModel.swift", "ios/Tests/NativeOfficialTemplateSmoke.swift"]],
  ["native-catalogue", ["ios/SpotterHealth/AppConfiguration.swift", "ios/SpotterHealth/NativeWorkoutModels.swift",
    "ios/SpotterHealth/NativeCatalogueData.swift", "ios/Tests/NativeCatalogueSmoke.swift"]],
  ["native-protein", ["ios/SpotterHealth/NativeWorkoutModels.swift", "ios/Tests/NativeProteinSmoke.swift"]],
  ["nutrition-goal", ["ios/SpotterHealth/NativeNutritionGoalModel.swift", "ios/Tests/NativeNutritionGoalSmoke.swift"]],
  ["body-trends", ["ios/SpotterHealth/NativeNutritionGoalModel.swift", "ios/SpotterHealth/NativeBodyTrendModel.swift",
    "ios/Tests/NativeBodyTrendSmoke.swift"]],
  ["apple-health-sync", ["ios/SpotterHealth/NativeAppleHealthSyncModel.swift", "ios/Tests/NativeAppleHealthSyncSmoke.swift"]],
  ["product-help", ["ios/SpotterHealth/NativeProductHelp.swift", "ios/Tests/NativeProductHelpSmoke.swift"]],
  ["native-heart-files", ["ios/SpotterHealth/HeartPayload.swift", "ios/SpotterHealth/NativeHeartFileImport.swift",
    "ios/SpotterHealth/NativeHeartWorkoutFiles.swift", "ios/Tests/NativeHeartFileSmoke.swift"]],
  ["watch-heart-rate", ["ios/SpotterHealth/NativeWorkoutModels.swift", "ios/SpotterHealth/NativeWatchHeartRatePacket.swift",
    "ios/SpotterHealth/NativeWatchTraining.swift", "ios/Tests/NativeWatchHeartRateSmoke.swift"]],
];

try {
  for (const [name, sources] of checks) {
    const binary = join(directory, name);
    execFileSync("swiftc", ["-module-cache-path", join(directory, "module-cache"), ...sources, "-o", binary], {
      cwd: root, stdio: ["ignore", "pipe", "pipe"],
    });
    const output = execFileSync(binary, [], { encoding: "utf8" });
    console.log(output.trim());
  }
} finally {
  await rm(directory, { recursive: true, force: true });
}
