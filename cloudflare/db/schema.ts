import { sql } from "drizzle-orm";
import { check, foreignKey, index, integer, primaryKey, sqliteTable, text, uniqueIndex } from "drizzle-orm/sqlite-core";

export const rooms = sqliteTable("rooms", {
  id: text().primaryKey(),
  invite: text().notNull().unique(),
  owner: text().notNull(),
});

export const members = sqliteTable("members", {
  user: text().primaryKey(),
  room: text().notNull().references(() => rooms.id),
  name: text().notNull(),
  shareNutrition: integer("share_nutrition", { mode: "boolean" }).notNull().default(true),
}, (table) => [index("members_room").on(table.room)]);

export const entries = sqliteTable("entries", {
  owner: text().notNull(),
  id: text().notNull(),
  kind: text().notNull(),
  payload: text().notNull(),
  updated: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.id] }),
  index("entries_owner_updated").on(table.owner, table.updated),
  // Queries reach this one by writing json_extract(payload, '$.date') exactly like this.
  index("entries_owner_kind_date").on(table.owner, table.kind, sql`json_extract(${table.payload}, '$.date')`),
]);

export const workoutHeart = sqliteTable("workout_heart", {
  owner: text().notNull(),
  workoutId: text("workout_id").notNull(),
  payload: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.workoutId] }),
  foreignKey({ columns: [table.owner, table.workoutId], foreignColumns: [entries.owner, entries.id] }).onDelete("cascade"),
]);

export const workoutHealthSummaries = sqliteTable("workout_health_summaries", {
  owner: text().notNull(),
  workoutId: text("workout_id").notNull(),
  payload: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.workoutId] }),
  foreignKey({ columns: [table.owner, table.workoutId], foreignColumns: [entries.owner, entries.id] }).onDelete("cascade"),
]);

export const personalLibrary = sqliteTable("personal_library", {
  owner: text().notNull(),
  kind: text().notNull(),
  id: text().notNull(),
  day: text(),
  payload: text().notNull(),
  updated: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.kind, table.id] }),
  index("personal_library_day").on(table.owner, table.kind, table.day),
]);


export const friendLinks = sqliteTable("friend_links", {
  firstId: text("first_id").notNull(),
  secondId: text("second_id").notNull(),
  firstName: text("first_name").notNull(),
  secondName: text("second_name").notNull(),
  linked: integer({ mode: "boolean" }).notNull().default(false),
  firstTraining: integer("first_training", { mode: "boolean" }).notNull().default(false),
  firstNutrition: integer("first_nutrition", { mode: "boolean" }).notNull().default(false),
  secondTraining: integer("second_training", { mode: "boolean" }).notNull().default(false),
  secondNutrition: integer("second_nutrition", { mode: "boolean" }).notNull().default(false),
  // Null keeps the diet preference already saved before status and details were split.
  firstNutritionStatus: integer("first_nutrition_status", { mode: "boolean" }),
  secondNutritionStatus: integer("second_nutrition_status", { mode: "boolean" }),
}, (table) => [
  primaryKey({ columns: [table.firstId, table.secondId] }),
  index("friend_links_second").on(table.secondId),
]);

export const friendInvites = sqliteTable("friend_invites", {
  owner: text().primaryKey(),
  name: text().notNull(),
  code: text().notNull().unique(),
  expiresAt: text("expires_at").notNull(),
});

export const friendFeedCheers = sqliteTable("friend_feed_cheers", {
  recipient: text().notNull(),
  day: text().notNull(),
  sender: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.recipient, table.day, table.sender] }),
  index("friend_feed_cheers_sender").on(table.sender),
  check("friend_feed_cheers_distinct_people", sql`${table.sender} <> ${table.recipient}`),
]);

export const buddyWorkoutAppointments = sqliteTable("buddy_workout_appointments", {
  id: text().primaryKey().notNull(),
  room: text().notNull().references(() => rooms.id, { onDelete: "cascade" }),
  sender: text().notNull(),
  recipient: text().notNull(),
  startsAt: integer("starts_at").notNull(),
  note: text().notNull().default(""),
  status: text({ enum: ["pending", "accepted", "declined", "cancelled"] }).notNull(),
}, (table) => [
  index("buddy_workout_appointments_room_starts").on(table.room, table.startsAt),
  index("buddy_workout_appointments_recipient").on(table.recipient),
  check("buddy_workout_appointments_distinct_people", sql`${table.sender} <> ${table.recipient}`),
]);

export const friendProfiles = sqliteTable("friend_profiles", {
  owner: text().primaryKey().notNull(),
  name: text().notNull(),
  searchName: text("search_name").notNull(),
  closed: integer({ mode: "boolean" }).notNull().default(false),
  discoverable: integer({ mode: "boolean" }).notNull().default(false),
  recentOnly: integer("recent_only", { mode: "boolean" }).notNull().default(false),
}, (table) => [index("friend_profiles_discoverable").on(table.discoverable, table.searchName)]);

export const friendRequests = sqliteTable("friend_requests", {
  firstId: text("first_id").notNull(),
  secondId: text("second_id").notNull(),
  id: text().notNull().unique(),
  sender: text().notNull(),
  receiver: text().notNull(),
  senderName: text("sender_name").notNull(),
  receiverName: text("receiver_name").notNull(),
  createdAt: text("created_at").notNull(),
}, (table) => [
  primaryKey({ columns: [table.firstId, table.secondId] }),
  index("friend_requests_sender").on(table.sender),
  index("friend_requests_receiver").on(table.receiver),
  check("friend_requests_members", sql`${table.firstId} < ${table.secondId} AND (${table.sender} = ${table.firstId} AND ${table.receiver} = ${table.secondId} OR ${table.sender} = ${table.secondId} AND ${table.receiver} = ${table.firstId})`),
]);

export const agentConnections = sqliteTable("agent_connections", {
  id: text().primaryKey().notNull(),
  owner: text().notNull(),
  name: text().notNull(),
  tokenHash: text("token_hash").notNull().unique(),
  scopes: text().notNull(),
  createdAt: text("created_at").notNull(),
  expiresAt: text("expires_at").notNull(),
  lastUsedAt: text("last_used_at"),
  revokedAt: text("revoked_at"),
}, (table) => [index("agent_connections_owner").on(table.owner, table.createdAt)]);

export const agentRateWindows = sqliteTable("agent_rate_windows", {
  connectionId: text("connection_id").notNull().references(() => agentConnections.id, { onDelete: "cascade" }),
  window: integer().notNull(),
  requests: integer().notNull(),
}, (table) => [primaryKey({ columns: [table.connectionId, table.window] })]);

export const agentPlanDrafts = sqliteTable("agent_plan_drafts", {
  owner: text().notNull(),
  id: text().notNull(),
  title: text().notNull(),
  payload: text().notNull(),
  contentHash: text("content_hash").notNull(),
  createdAt: text("created_at").notNull(),
  expiresAt: text("expires_at").notNull(),
  status: text().notNull().default("draft"),
  result: text(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.id] }),
  check("agent_plan_draft_status", sql`${table.status} IN ('draft', 'committed')`),
]);

export const agentDraftItems = sqliteTable("agent_draft_items", {
  owner: text().notNull(),
  draftId: text("draft_id").notNull(),
  planId: text("plan_id").notNull(),
  wasAdded: integer("was_added").notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.draftId, table.planId] }),
  foreignKey({ columns: [table.owner, table.draftId], foreignColumns: [agentPlanDrafts.owner, agentPlanDrafts.id] }).onDelete("cascade"),
]);

export const agentTemplateChanges = sqliteTable("agent_template_changes", {
  id: text().primaryKey().notNull(),
  owner: text().notNull(),
  connectionId: text("connection_id").notNull().references(() => agentConnections.id, { onDelete: "cascade" }),
  templateId: text("template_id").notNull(),
  templateRevision: text("template_revision").notNull(),
  nextPayload: text("next_payload"),
  expiresAt: text("expires_at").notNull(),
  commitKey: text("commit_key"),
  result: text(),
}, (table) => [index("agent_template_changes_expiry").on(table.connectionId, table.expiresAt)]);

export const trainingPrograms = sqliteTable("training_programs", {
  owner: text().notNull(),
  id: text().notNull(),
  payload: text().notNull(),
  revision: text().notNull(),
  updatedAt: text("updated_at").notNull(),
  scheduledAt: text("scheduled_at"),
  lastCommit: text("last_commit"),
}, (table) => [primaryKey({ columns: [table.owner, table.id] })]);

export const programRules = sqliteTable("program_rules", {
  owner: text().primaryKey().notNull(),
  payload: text().notNull(),
  revision: text().notNull(),
  updatedAt: text("updated_at").notNull(),
});

export const programPlanLinks = sqliteTable("program_plan_links", {
  owner: text().notNull(),
  programId: text("program_id").notNull(),
  sessionId: text("session_id").notNull(),
  payload: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.programId, table.sessionId] }),
  foreignKey({ columns: [table.owner, table.programId], foreignColumns: [trainingPrograms.owner, trainingPrograms.id] }).onDelete("cascade"),
]);

export const programCommits = sqliteTable("program_commits", {
  owner: text().notNull(),
  programId: text("program_id").notNull(),
  revision: text().notNull(),
  previewToken: text("preview_token").notNull(),
  payload: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.programId, table.revision, table.previewToken] }),
  foreignKey({ columns: [table.owner, table.programId], foreignColumns: [trainingPrograms.owner, trainingPrograms.id] }).onDelete("cascade"),
]);

export const coachingInvites = sqliteTable("coaching_invites", {
  coachId: text("coach_id").primaryKey().notNull(),
  coachName: text("coach_name").notNull(),
  codeHash: text("code_hash").notNull().unique(),
  expiresAt: text("expires_at").notNull(),
  claimedBy: text("claimed_by"),
  claimedAt: text("claimed_at"),
  claimNonce: text("claim_nonce"),
});

export const coachingLinks = sqliteTable("coaching_links", {
  id: text().primaryKey().notNull(),
  coachId: text("coach_id").notNull(),
  coachName: text("coach_name").notNull(),
  studentId: text("student_id").notNull(),
  studentName: text("student_name").notNull(),
  shareDetails: integer("share_details").notNull().default(0),
  createdAt: text("created_at").notNull(),
  endedAt: text("ended_at"),
}, (table) => [
  uniqueIndex("coaching_links_active_pair").on(table.coachId, table.studentId).where(sql`${table.endedAt} IS NULL`),
  index("coaching_links_student").on(table.studentId, table.createdAt),
]);

export const coachingAssignments = sqliteTable("coaching_assignments", {
  id: text().primaryKey().notNull(),
  linkId: text("link_id").notNull().references(() => coachingLinks.id),
  coachId: text("coach_id").notNull(),
  studentId: text("student_id").notNull(),
  requestHash: text("request_hash").notNull(),
  kind: text().notNull(),
  payload: text().notNull(),
  revision: text().notNull(),
  programId: text("program_id").notNull().unique(),
  note: text().notNull().default(""),
  status: text().notNull().default("pending"),
  createdAt: text("created_at").notNull(),
  acceptedAt: text("accepted_at"),
  result: text(),
  feedback: text(),
  feedbackAt: text("feedback_at"),
}, (table) => [
  index("coaching_assignments_coach").on(table.coachId, table.createdAt),
  index("coaching_assignments_student").on(table.studentId, table.createdAt),
  check("coaching_assignment_kind", sql`${table.kind} IN ('plan', 'program')`),
  check("coaching_assignment_status", sql`${table.status} IN ('pending', 'accepted', 'declined', 'cancelled')`),
]);

export const coachingLessons = sqliteTable("coaching_lessons", {
  id: text().primaryKey().notNull(),
  linkId: text("link_id").notNull().references(() => coachingLinks.id),
  delta: integer().notNull(),
  note: text().notNull(),
  reverses: text(),
  createdAt: text("created_at").notNull(),
}, (table) => [
  index("coaching_lessons_link").on(table.linkId, table.createdAt),
  uniqueIndex("coaching_lessons_reversal").on(table.linkId, table.reverses),
  check("coaching_lessons_delta", sql`${table.delta} BETWEEN -1000 AND 1000 AND ${table.delta} != 0`),
]);

export const aiCoachQuota = sqliteTable("ai_coach_quota", {
  day: integer().notNull(),
  owner: text().notNull(),
  requests: integer().notNull(),
}, (table) => [primaryKey({ columns: [table.day, table.owner] })]);

export const aiCoachBudget = sqliteTable("ai_coach_budget", {
  month: text().notNull(),
  owner: text().notNull(),
  chargedNanos: integer("charged_nanos").notNull(),
}, (table) => [
  primaryKey({ columns: [table.month, table.owner] }),
  check("ai_coach_budget_cap", sql`${table.chargedNanos} BETWEEN 0 AND 10000000000`),
]);

export const spotterAccessAccounts = sqliteTable("spotter_access_accounts", {
  id: text().primaryKey().notNull(),
  email: text().notNull().unique(),
  displayName: text("display_name").notNull(),
  accessHash: text("access_hash").notNull(),
}, (table) => [
  check("spotter_access_email_lowercase", sql`lower(${table.email}) = ${table.email}`),
  check("spotter_access_hash_hex", sql`length(${table.accessHash}) = 64 AND ${table.accessHash} NOT GLOB '*[^0-9a-f]*'`),
]);

export const exerciseDemonstrations = sqliteTable("exercise_demonstrations", {
  owner: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  exerciseKey: text("exercise_key").notNull(),
  gif: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.exerciseKey] }),
  check("exercise_demo_gif_size", sql`length(${table.gif}) BETWEEN 4 AND 1048576`),
]);

export const socialRemarks = sqliteTable("social_remarks", {
  owner: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  contact: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  remark: text().notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.contact] }),
  index("social_remarks_contact").on(table.contact),
  check("social_remark_contact", sql`${table.owner} <> ${table.contact}`),
  check("social_remark_length", sql`length(${table.remark}) BETWEEN 1 AND 40`),
]);

export const socialBlocks = sqliteTable("social_blocks", {
  owner: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  blocked: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  createdAt: text("created_at").notNull(),
}, (table) => [
  primaryKey({ columns: [table.owner, table.blocked] }),
  index("social_blocks_blocked").on(table.blocked),
  check("social_block_distinct_people", sql`${table.owner} <> ${table.blocked}`),
]);

export const socialReports = sqliteTable("social_reports", {
  id: text().primaryKey().notNull(),
  reporter: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  reported: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  reportedName: text("reported_name").notNull(),
  reason: text({ enum: ["harassment", "inappropriate", "impersonation", "spam", "other"] }).notNull(),
  details: text().notNull().default(""),
  createdAt: text("created_at").notNull(),
  resolvedAt: text("resolved_at"),
  resolution: text(),
}, (table) => [
  uniqueIndex("social_reports_open").on(table.reporter, table.reported).where(sql`${table.resolvedAt} IS NULL`),
  index("social_reports_reported").on(table.reported),
  index("social_reports_pending").on(table.resolvedAt, table.createdAt),
  check("social_report_reason", sql`${table.reason} IN ('harassment', 'inappropriate', 'impersonation', 'spam', 'other')`),
  check("social_report_distinct_people", sql`${table.reporter} <> ${table.reported}`),
  check("social_report_details_length", sql`length(${table.details}) <= 300`),
]);

export const spotterAccountAvatars = sqliteTable("spotter_account_avatars", {
  owner: text().primaryKey().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  image: text().notNull(),
}, (table) => [
  check("spotter_avatar_image_length", sql`length(${table.image}) BETWEEN 4 AND 80000`),
]);

export const spotterAccountHandles = sqliteTable("spotter_account_handles", {
  owner: text().primaryKey().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  username: text().notNull(),
  tag: text().notNull(),
}, (table) => [
  uniqueIndex("spotter_account_handles_username_tag_unique").on(table.username, table.tag),
  check("spotter_handle_username", sql`length(${table.username}) BETWEEN 3 AND 24
    AND ${table.username} NOT GLOB '*[^a-z0-9._]*'
    AND substr(${table.username}, 1, 1) GLOB '[a-z0-9]'
    AND substr(${table.username}, -1, 1) GLOB '[a-z0-9]'`),
  check("spotter_handle_tag", sql`${table.tag} GLOB '[0-9][0-9][0-9][0-9]'`),
]);

export const buddyRequests = sqliteTable("buddy_requests", {
  firstId: text("first_id").notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  secondId: text("second_id").notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  id: text().notNull().unique(),
  sender: text().notNull(),
  receiver: text().notNull(),
  senderName: text("sender_name").notNull(),
  receiverName: text("receiver_name").notNull(),
  createdAt: text("created_at").notNull(),
  senderShareNutrition: integer("sender_share_nutrition", { mode: "boolean" }),
}, (table) => [
  primaryKey({ columns: [table.firstId, table.secondId] }),
  index("buddy_requests_second").on(table.secondId),
  check("buddy_requests_members", sql`${table.firstId} < ${table.secondId}
    AND (${table.sender} = ${table.firstId} AND ${table.receiver} = ${table.secondId}
      OR ${table.sender} = ${table.secondId} AND ${table.receiver} = ${table.firstId})`),
]);

export const spotterAccessSessions = sqliteTable("spotter_access_sessions", {
  tokenHash: text("token_hash").primaryKey().notNull(),
  accountId: text("account_id").notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  expiresAt: integer("expires_at").notNull(),
}, (table) => [
  index("spotter_access_sessions_expiry").on(table.expiresAt),
  index("spotter_access_sessions_account").on(table.accountId),
]);

export const notificationPreferences = sqliteTable("notification_preferences", {
  owner: text().primaryKey().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  buddyReminders: integer("buddy_reminders", { mode: "boolean" }).notNull().default(true),
  friendWorkouts: integer("friend_workouts", { mode: "boolean" }).notNull().default(true),
});

export const notificationDevices = sqliteTable("notification_devices", {
  installationId: text("installation_id").primaryKey().notNull(),
  owner: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  sessionHash: text("session_hash").notNull().references(() => spotterAccessSessions.tokenHash, { onDelete: "cascade" }),
  token: text().notNull().unique(),
  environment: text({ enum: ["production", "development"] }).notNull(),
  updatedAt: integer("updated_at").notNull(),
}, (table) => [
  index("notification_devices_owner_updated").on(table.owner, table.updatedAt),
  check("notification_device_environment", sql`${table.environment} IN ('production', 'development')`),
]);

export const notifications = sqliteTable("notifications", {
  id: text().primaryKey().notNull(),
  recipient: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  actor: text().notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  kind: text({ enum: ["buddy-reminder", "friend-workout"] }).notNull(),
  reference: text().notNull(),
  createdAt: integer("created_at").notNull(),
  readAt: integer("read_at"),
}, (table) => [
  index("notifications_recipient_created").on(table.recipient, table.createdAt),
  index("notifications_actor").on(table.actor),
  uniqueIndex("notifications_friend_workout_once").on(table.recipient, table.actor, table.reference)
    .where(sql`${table.kind} = 'friend-workout'`),
  check("notification_kind", sql`${table.kind} IN ('buddy-reminder', 'friend-workout')`),
  check("notification_distinct_people", sql`${table.recipient} <> ${table.actor}`),
]);

export const spotterOAuthIdentities = sqliteTable("spotter_oauth_identities", {
  provider: text().notNull(),
  subject: text().notNull(),
  accountId: text("account_id").notNull().references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  appleCredential: text("apple_credential"),
  appleAppCredential: text("apple_app_credential"),
}, (table) => [
  primaryKey({ columns: [table.provider, table.subject] }),
  uniqueIndex("spotter_oauth_account_provider").on(table.accountId, table.provider),
  check("spotter_oauth_identity_provider", sql`${table.provider} IN ('apple','google')`),
]);

export const spotterOAuthFlows = sqliteTable("spotter_oauth_flows", {
  stateHash: text("state_hash").primaryKey().notNull(),
  provider: text().notNull(),
  accountId: text("account_id").references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  sessionHash: text("session_hash"),
  native: integer().$type<0 | 1 | 2>().notNull(),
  proof: text().notNull(),
  nonce: text().notNull(),
  pkce: text(),
  expiresAt: integer("expires_at").notNull(),
}, (table) => [index("spotter_oauth_flow_expiry").on(table.expiresAt)]);

export const spotterOAuthGrants = sqliteTable("spotter_oauth_grants", {
  codeHash: text("code_hash").primaryKey().notNull(),
  stateHash: text("state_hash").notNull(),
  provider: text().notNull(),
  accountId: text("account_id").references(() => spotterAccessAccounts.id, { onDelete: "cascade" }),
  sessionHash: text("session_hash"),
  native: integer({ mode: "boolean" }).notNull(),
  proof: text().notNull(),
  subject: text().notNull(),
  email: text(),
  displayName: text("display_name"),
  appleCredential: text("apple_credential"),
  expiresAt: integer("expires_at").notNull(),
}, (table) => [index("spotter_oauth_grant_expiry").on(table.expiresAt)]);
