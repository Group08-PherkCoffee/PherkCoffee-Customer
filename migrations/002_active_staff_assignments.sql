-- DDL commits independently of the migration history insert in MySQL.
-- Skip the ALTER if startup was interrupted after the column was committed.
SET @staff_activity_ddl = IF(
  EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'staff'
      AND COLUMN_NAME = 'is_active'
  ),
  'SELECT 1',
  'ALTER TABLE staff ADD COLUMN is_active TINYINT NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1))'
);
PREPARE staff_activity_stmt FROM @staff_activity_ddl;
EXECUTE staff_activity_stmt;
DEALLOCATE PREPARE staff_activity_stmt;
