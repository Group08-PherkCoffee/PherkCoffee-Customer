-- Customer and staff share the same transactional schema.
CREATE TABLE IF NOT EXISTS accounts (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  email VARCHAR(254) COLLATE utf8mb4_bin NOT NULL UNIQUE,
  display_name VARCHAR(120) NOT NULL,
  password_hash VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS cafes (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  name VARCHAR(120) NOT NULL,
  location VARCHAR(254),
  description TEXT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS staff (
  cafe_id BIGINT NOT NULL,
  account_id BIGINT NOT NULL,
  role ENUM('manager', 'staff') NOT NULL,
  PRIMARY KEY (cafe_id, account_id),
  FOREIGN KEY (cafe_id) REFERENCES cafes(id),
  FOREIGN KEY (account_id) REFERENCES accounts(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS sessions (
  token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  account_id BIGINT NOT NULL,
  expires_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  INDEX sessions_expiry (expires_at),
  FOREIGN KEY (account_id) REFERENCES accounts(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS memberships (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  account_id BIGINT NOT NULL,
  points_balance BIGINT NOT NULL DEFAULT 0 CHECK (points_balance >= 0),
  public_member_id VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL UNIQUE,
  UNIQUE (cafe_id, account_id),
  UNIQUE (id, cafe_id),
  FOREIGN KEY (cafe_id) REFERENCES cafes(id),
  FOREIGN KEY (account_id) REFERENCES accounts(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS cafe_earning_rules (
  cafe_id BIGINT PRIMARY KEY,
  points_per_dollar INT NOT NULL CHECK (points_per_dollar BETWEEN 1 AND 1000000),
  rounding_mode ENUM('FLOOR', 'HALF_UP') NOT NULL,
  updated_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  FOREIGN KEY (cafe_id) REFERENCES cafes(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS purchases (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  membership_id BIGINT NOT NULL,
  cashier_account_id BIGINT NOT NULL,
  amount_cents BIGINT NOT NULL CHECK (amount_cents BETWEEN 1 AND 100000000),
  receipt_reference VARCHAR(80) NOT NULL,
  receipt_normalized VARCHAR(240) COLLATE utf8mb4_bin NOT NULL,
  awarded_points BIGINT NOT NULL CHECK (awarded_points >= 0),
  rate_snapshot INT NOT NULL CHECK (rate_snapshot BETWEEN 1 AND 1000000),
  rounding_snapshot ENUM('FLOOR', 'HALF_UP') NOT NULL,
  created_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  UNIQUE (cafe_id, receipt_normalized),
  UNIQUE (id, cafe_id, membership_id),
  FOREIGN KEY (membership_id, cafe_id) REFERENCES memberships(id, cafe_id),
  FOREIGN KEY (cafe_id, cashier_account_id) REFERENCES staff(cafe_id, account_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS rewards (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  name VARCHAR(120) NOT NULL CHECK (CHAR_LENGTH(TRIM(name)) > 0),
  description VARCHAR(500),
  points_cost INT NOT NULL CHECK (points_cost > 0),
  is_active INT NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
  created_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  updated_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  UNIQUE (id, cafe_id),
  INDEX rewards_cafe_status (cafe_id, is_active, id),
  FOREIGN KEY (cafe_id) REFERENCES cafes(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS redemption_requests (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  membership_id BIGINT NOT NULL,
  reward_id BIGINT NOT NULL,
  token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL UNIQUE,
  reward_name_snapshot VARCHAR(120) NOT NULL,
  points_cost_snapshot INT NOT NULL CHECK (points_cost_snapshot > 0),
  created_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  expires_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  consumed_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin,
  UNIQUE (id, cafe_id, membership_id, reward_id),
  FOREIGN KEY (membership_id, cafe_id) REFERENCES memberships(id, cafe_id),
  FOREIGN KEY (reward_id, cafe_id) REFERENCES rewards(id, cafe_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS redemptions (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  membership_id BIGINT NOT NULL,
  reward_id BIGINT NOT NULL,
  request_id BIGINT NOT NULL UNIQUE,
  reward_name_snapshot VARCHAR(120) NOT NULL,
  points_spent INT NOT NULL CHECK (points_spent > 0),
  cashier_account_id BIGINT NOT NULL,
  confirmed_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  UNIQUE (id, cafe_id, membership_id),
  FOREIGN KEY (request_id, cafe_id, membership_id, reward_id)
    REFERENCES redemption_requests(id, cafe_id, membership_id, reward_id),
  FOREIGN KEY (cafe_id, cashier_account_id) REFERENCES staff(cafe_id, account_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS points (
  id BIGINT PRIMARY KEY AUTO_INCREMENT,
  cafe_id BIGINT NOT NULL,
  membership_id BIGINT NOT NULL,
  type ENUM('earned', 'redeemed') NOT NULL,
  delta BIGINT NOT NULL,
  purchase_id BIGINT UNIQUE,
  redemption_id BIGINT UNIQUE,
  description VARCHAR(120) NOT NULL,
  created_at VARCHAR(27) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  INDEX points_membership_activity (cafe_id, membership_id, created_at DESC, id DESC),
  FOREIGN KEY (membership_id, cafe_id) REFERENCES memberships(id, cafe_id),
  FOREIGN KEY (purchase_id, cafe_id, membership_id)
    REFERENCES purchases(id, cafe_id, membership_id),
  FOREIGN KEY (redemption_id, cafe_id, membership_id)
    REFERENCES redemptions(id, cafe_id, membership_id),
  CHECK (
    (type = 'earned' AND delta > 0 AND purchase_id IS NOT NULL AND redemption_id IS NULL)
    OR (type = 'redeemed' AND delta < 0 AND redemption_id IS NOT NULL AND purchase_id IS NULL)
  )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
