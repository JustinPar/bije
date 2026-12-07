-- Android push (#74): the device's Firebase Cloud Messaging token, beside the APNs one. Additive:
-- a rolled-back binary ignores it and Android devices get no push, as before.
ALTER TABLE devices ADD COLUMN fcm_token TEXT;
