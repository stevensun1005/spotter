"use client";

import { prefetchCatalogue } from "@/features/exercises/open-gym";
import { lateView, loadLater } from "@/shared/late-view";

// The order is the order they load in once the home page has its records.
// The exercise list comes first: a workout uses it for demos and suggested weights.
loadLater(prefetchCatalogue);
export const NutritionView = lateView(() => import("@/features/nutrition/nutrition-view").then((module) => module.NutritionView));
export const PlanAssistant = lateView(() => import("@/features/import/plan-assistant").then((module) => module.PlanAssistant));
export const CoachMealPhoto = lateView(() => import("@/features/nutrition/meal-editor").then((module) => module.CoachMealPhoto));
export const Stats = lateView(() => import("@/features/stats/stats").then((module) => module.Stats));
export const FriendsView = lateView(() => import("@/features/friends/friends-view").then((module) => module.FriendsView));
export const BuddyFinder = lateView(() => import("@/features/friends/friends-view").then((module) => module.BuddyFinder));
export const BodyView = lateView(() => import("@/features/body/body-view").then((module) => module.BodyView));
export const ProgramView = lateView(() => import("@/features/programs/program-view").then((module) => module.ProgramView));
export const SettingsContent = lateView(() => import("@/features/settings/settings-content").then((module) => module.SettingsContent));
export const ProteinWarehouse = lateView(() => import("@/features/settings/protein-warehouse").then((module) => module.ProteinWarehouse));
export const ImportView = lateView(() => import("@/features/import/import-view").then((module) => module.ImportView));
export const DataView = lateView(() => import("@/features/data/data-view").then((module) => module.DataView));
export const AgentPack = lateView(() => import("@/features/agent/agent-pack").then((module) => module.AgentPack));
export const CoachingView = lateView(() => import("@/features/coaching/coaching-view").then((module) => module.CoachingView));
