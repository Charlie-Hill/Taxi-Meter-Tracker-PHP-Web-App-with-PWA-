<?php
// Example configuration. install.php writes the real config.php for you;
// you only need this file if you prefer to create config.php by hand
// (copy it to config.php and fill in your database details).
return array (
  'db' => array (
    'host' => 'localhost',
    'port' => 3306,
    'name' => 'taxi_app',
    'user' => 'taxi_user',
    'pass' => 'change-me',
    'charset' => 'utf8mb4',
  ),
  // Leave empty to auto-detect, or set e.g. 'https://taxi.example.co.uk/' if behind a proxy.
  'app_url' => '',
  'timezone' => 'Europe/London',
  // A real contact address is sent in the User-Agent to OpenStreetMap services (their usage policy asks for it).
  'contact_email' => '',
  // true shows PHP error details in API responses. Keep false in production.
  'debug' => false,
  'tiles' => array (
    'light' => array (
      'url' => 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      'attribution' => '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
      'maxZoom' => 19,
    ),
    // Night mode: the OSM tiles with a CSS dark filter (no API key).
    // For a dedicated dark tile provider, set its url/attribution and remove 'filter'.
    'dark' => array (
      'url' => 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      'attribution' => '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
      'maxZoom' => 19,
      'filter' => 'dark',
    ),
  ),
  // OSRM routing server. The public demo server is fine for testing / light use;
  // self-host OSRM (or use a commercial OSRM-compatible API) for a busy fleet.
  'routing_url' => 'https://router.project-osrm.org',
  'geocoder' => array (
    'photon' => 'https://photon.komoot.io',
    'nominatim' => 'https://nominatim.openstreetmap.org',
    'postcodes' => 'https://api.postcodes.io',
  ),
);
