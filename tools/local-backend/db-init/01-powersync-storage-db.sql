-- Separate database for PowerSync's own bucket/operation storage
-- (storage.type = postgresql in powersync/service.yaml).
create database powersync_storage;
