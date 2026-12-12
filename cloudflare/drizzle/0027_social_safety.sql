CREATE TABLE `social_blocks` (
	`owner` text NOT NULL,
	`blocked` text NOT NULL,
	`created_at` text NOT NULL,
	PRIMARY KEY(`owner`, `blocked`),
	FOREIGN KEY (`owner`) REFERENCES `spotter_access_accounts`(`id`) ON UPDATE no action ON DELETE cascade,
	FOREIGN KEY (`blocked`) REFERENCES `spotter_access_accounts`(`id`) ON UPDATE no action ON DELETE cascade,
	CONSTRAINT "social_block_distinct_people" CHECK("social_blocks"."owner" <> "social_blocks"."blocked")
);
--> statement-breakpoint
CREATE INDEX `social_blocks_blocked` ON `social_blocks` (`blocked`);--> statement-breakpoint
CREATE TABLE `social_reports` (
	`id` text PRIMARY KEY NOT NULL,
	`reporter` text NOT NULL,
	`reported` text NOT NULL,
	`reported_name` text NOT NULL,
	`reason` text NOT NULL,
	`details` text DEFAULT '' NOT NULL,
	`created_at` text NOT NULL,
	`resolved_at` text,
	`resolution` text,
	FOREIGN KEY (`reporter`) REFERENCES `spotter_access_accounts`(`id`) ON UPDATE no action ON DELETE cascade,
	FOREIGN KEY (`reported`) REFERENCES `spotter_access_accounts`(`id`) ON UPDATE no action ON DELETE cascade,
	CONSTRAINT "social_report_reason" CHECK("social_reports"."reason" IN ('harassment', 'inappropriate', 'impersonation', 'spam', 'other')),
	CONSTRAINT "social_report_distinct_people" CHECK("social_reports"."reporter" <> "social_reports"."reported"),
	CONSTRAINT "social_report_details_length" CHECK(length("social_reports"."details") <= 300)
);
--> statement-breakpoint
CREATE UNIQUE INDEX `social_reports_open` ON `social_reports` (`reporter`,`reported`) WHERE "social_reports"."resolved_at" IS NULL;--> statement-breakpoint
CREATE INDEX `social_reports_reported` ON `social_reports` (`reported`);--> statement-breakpoint
CREATE INDEX `social_reports_pending` ON `social_reports` (`resolved_at`,`created_at`);