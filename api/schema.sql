-- Taxi Meter PWA schema (MySQL 5.7+ / MariaDB 10.2+). All times are UTC.

CREATE TABLE IF NOT EXISTS users (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  email VARCHAR(190) NOT NULL,
  name VARCHAR(120) NOT NULL,
  phone VARCHAR(40) NULL,
  badge_no VARCHAR(60) NULL,
  role VARCHAR(10) NOT NULL DEFAULT 'driver',
  password_hash VARCHAR(255) NOT NULL,
  vehicle_id INT UNSIGNED NULL,
  active TINYINT(1) NOT NULL DEFAULT 1,
  prefs TEXT NULL,
  created_at DATETIME NOT NULL,
  last_login_at DATETIME NULL,
  UNIQUE KEY uq_users_email (email)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS auth_tokens (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id INT UNSIGNED NOT NULL,
  token_hash CHAR(64) NOT NULL,
  created_at DATETIME NOT NULL,
  last_used_at DATETIME NULL,
  expires_at DATETIME NOT NULL,
  user_agent VARCHAR(255) NULL,
  UNIQUE KEY uq_token (token_hash),
  KEY idx_token_user (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS vehicles (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  reg VARCHAR(20) NOT NULL,
  make VARCHAR(60) NULL,
  model VARCHAR(60) NULL,
  colour VARCHAR(40) NULL,
  plate_no VARCHAR(40) NULL,
  seats TINYINT UNSIGNED NOT NULL DEFAULT 4,
  wheelchair TINYINT(1) NOT NULL DEFAULT 0,
  active TINYINT(1) NOT NULL DEFAULT 1,
  created_at DATETIME NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS tariffs (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(60) NOT NULL,
  code VARCHAR(10) NOT NULL,
  initial_pence INT NOT NULL,
  initial_m INT NOT NULL,
  inc_pence INT NOT NULL,
  inc_m INT NOT NULL,
  inc_s INT NOT NULL DEFAULT 0,
  min_fare_pence INT NOT NULL DEFAULT 0,
  rules TEXT NULL,
  priority INT NOT NULL DEFAULT 0,
  is_default TINYINT(1) NOT NULL DEFAULT 0,
  active TINYINT(1) NOT NULL DEFAULT 1,
  sort INT NOT NULL DEFAULT 0
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS extras (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(60) NOT NULL,
  amount_pence INT NOT NULL,
  active TINYINT(1) NOT NULL DEFAULT 1,
  sort INT NOT NULL DEFAULT 0
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS settings (
  k VARCHAR(64) NOT NULL PRIMARY KEY,
  v TEXT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS bookings (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  token CHAR(32) NOT NULL,
  source VARCHAR(10) NOT NULL DEFAULT 'web',
  status VARCHAR(12) NOT NULL DEFAULT 'pending',
  customer_name VARCHAR(120) NOT NULL,
  customer_phone VARCHAR(40) NULL,
  customer_email VARCHAR(190) NULL,
  pickup_address VARCHAR(255) NOT NULL,
  pickup_lat DOUBLE NULL,
  pickup_lng DOUBLE NULL,
  dropoff_address VARCHAR(255) NULL,
  dropoff_lat DOUBLE NULL,
  dropoff_lng DOUBLE NULL,
  pickup_at DATETIME NOT NULL,
  passengers TINYINT UNSIGNED NOT NULL DEFAULT 1,
  luggage TINYINT UNSIGNED NOT NULL DEFAULT 0,
  notes VARCHAR(500) NULL,
  quote_pence INT NULL,
  quote_high_pence INT NULL,
  distance_m INT NULL,
  duration_s INT NULL,
  route_polyline MEDIUMTEXT NULL,
  driver_id INT UNSIGNED NULL,
  trip_id INT UNSIGNED NULL,
  created_by INT UNSIGNED NULL,
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  UNIQUE KEY uq_booking_token (token),
  KEY idx_booking_status (status, pickup_at),
  KEY idx_booking_driver (driver_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS trips (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  uuid CHAR(36) NOT NULL,
  driver_id INT UNSIGNED NOT NULL,
  vehicle_id INT UNSIGNED NULL,
  booking_id INT UNSIGNED NULL,
  status VARCHAR(12) NOT NULL DEFAULT 'active',
  started_at DATETIME NOT NULL,
  ended_at DATETIME NULL,
  start_lat DOUBLE NULL,
  start_lng DOUBLE NULL,
  end_lat DOUBLE NULL,
  end_lng DOUBLE NULL,
  start_address VARCHAR(255) NULL,
  end_address VARCHAR(255) NULL,
  distance_m INT NOT NULL DEFAULT 0,
  duration_s INT NOT NULL DEFAULT 0,
  waiting_s INT NOT NULL DEFAULT 0,
  tariff_log TEXT NULL,
  fare_pence INT NOT NULL DEFAULT 0,
  extras_json TEXT NULL,
  extras_pence INT NOT NULL DEFAULT 0,
  min_fare_adj_pence INT NOT NULL DEFAULT 0,
  tip_pence INT NOT NULL DEFAULT 0,
  discount_pence INT NOT NULL DEFAULT 0,
  total_pence INT NOT NULL DEFAULT 0,
  payment_method VARCHAR(12) NULL,
  passenger_name VARCHAR(120) NULL,
  passenger_email VARCHAR(190) NULL,
  passenger_phone VARCHAR(40) NULL,
  notes VARCHAR(500) NULL,
  route_polyline MEDIUMTEXT NULL,
  receipt_token CHAR(32) NULL,
  receipt_emailed_at DATETIME NULL,
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  UNIQUE KEY uq_trip_uuid (uuid),
  UNIQUE KEY uq_trip_receipt (receipt_token),
  KEY idx_trip_driver (driver_id, started_at),
  KEY idx_trip_started (started_at),
  KEY idx_trip_status (status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS trip_points (
  trip_id INT UNSIGNED NOT NULL,
  seq INT UNSIGNED NOT NULL,
  lat DOUBLE NOT NULL,
  lng DOUBLE NOT NULL,
  ts BIGINT NOT NULL,
  speed FLOAT NULL,
  acc FLOAT NULL,
  PRIMARY KEY (trip_id, seq)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS saved_routes (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id INT UNSIGNED NOT NULL,
  name VARCHAR(120) NOT NULL,
  source VARCHAR(10) NOT NULL DEFAULT 'plan',
  trip_id INT UNSIGNED NULL,
  from_label VARCHAR(255) NULL,
  from_lat DOUBLE NULL,
  from_lng DOUBLE NULL,
  to_label VARCHAR(255) NULL,
  to_lat DOUBLE NULL,
  to_lng DOUBLE NULL,
  waypoints TEXT NULL,
  polyline MEDIUMTEXT NULL,
  distance_m INT NULL,
  duration_s INT NULL,
  shared TINYINT(1) NOT NULL DEFAULT 0,
  created_at DATETIME NOT NULL,
  KEY idx_routes_user (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS driver_status (
  user_id INT UNSIGNED NOT NULL PRIMARY KEY,
  status VARCHAR(10) NOT NULL DEFAULT 'offline',
  lat DOUBLE NULL,
  lng DOUBLE NULL,
  heading FLOAT NULL,
  speed FLOAT NULL,
  acc FLOAT NULL,
  updated_at DATETIME NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS rate_limits (
  k VARCHAR(120) NOT NULL PRIMARY KEY,
  window_start INT UNSIGNED NOT NULL,
  hits INT UNSIGNED NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
