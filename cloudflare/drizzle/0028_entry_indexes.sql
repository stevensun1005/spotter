CREATE INDEX `entries_owner_updated` ON `entries` (`owner`,`updated`);--> statement-breakpoint
CREATE INDEX `entries_owner_kind_date` ON `entries` (`owner`,`kind`,json_extract("payload", '$.date'));