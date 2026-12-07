-- Web Push (#70): the browser's push subscription (endpoint and keys, JSON) of a web device, beside the
-- APNs and FCM tokens. Additive: a rolled-back binary ignores it and the web gets no push, as before.
ALTER TABLE devices ADD COLUMN web_push TEXT;
