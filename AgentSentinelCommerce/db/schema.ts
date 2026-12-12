import { sqliteTable, text, integer, index } from "drizzle-orm/sqlite-core";
export const trials = sqliteTable("trials", { deviceHash: text("device_hash").primaryKey(), startedAt: integer("started_at").notNull(), expiresAt: integer("expires_at").notNull() });

export const rateLimits = sqliteTable("rate_limits", { key: text("key").primaryKey(), count: integer("count").notNull(), expiresAt: integer("expires_at").notNull() }, table => [index("rate_limits_expiry").on(table.expiresAt)]);
