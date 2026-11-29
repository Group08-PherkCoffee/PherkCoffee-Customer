CREATE TABLE IF NOT EXISTS cafe_subscriptions (
  cafe_id BIGINT PRIMARY KEY,
  started_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  renews_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  FOREIGN KEY (cafe_id) REFERENCES cafes(id),
  CHECK (renews_at > started_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- An ALTER can commit before the runner records the migration version.
SET @report_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE()
    AND TABLE_NAME='purchases' AND INDEX_NAME='purchases_owner_report'),
  'SELECT 1',
  'CREATE INDEX purchases_owner_report ON purchases(cafe_id, created_at DESC, id DESC)'
);
PREPARE report_stmt FROM @report_ddl;
EXECUTE report_stmt;
DEALLOCATE PREPARE report_stmt;

SET @report_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE()
    AND TABLE_NAME='redemptions' AND INDEX_NAME='redemptions_owner_report'),
  'SELECT 1',
  'CREATE INDEX redemptions_owner_report ON redemptions(cafe_id, confirmed_at DESC, id DESC)'
);
PREPARE report_stmt FROM @report_ddl;
EXECUTE report_stmt;
DEALLOCATE PREPARE report_stmt;
