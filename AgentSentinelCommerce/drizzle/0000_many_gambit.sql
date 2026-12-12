CREATE TABLE `trials` (
	`device_hash` text PRIMARY KEY NOT NULL,
	`started_at` integer NOT NULL,
	`expires_at` integer NOT NULL
);
