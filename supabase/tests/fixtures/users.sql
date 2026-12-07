-- Each test includes this file inside its own transaction.
CREATE TEMP TABLE test_users AS
SELECT gen_random_uuid() AS user_a, gen_random_uuid() AS user_b;

INSERT INTO auth.users (id, email, aud, role)
SELECT id, id::text || '@example.com', 'authenticated', 'authenticated'
FROM test_users
CROSS JOIN LATERAL (VALUES (user_a), (user_b)) AS users(id);
