-- =====================================================
-- caner_03_tests.sql
-- Caner Koldemir
--
-- These are the tests I used to prove that my tables and triggers
-- enforce the donation rules. For each rule I inserted or updated
-- data on purpose and checked whether the database accepted it or
-- rejected it with the expected message. Each "Expected" comment
-- shows the result I got.
--
-- Every test set removes its own rows at the end, so the shared
-- database stays clean.
--
-- How I ran them: one statement at a time in a single VS Code query
-- tab, because the @variables are lost if the tab or connection
-- changes.
-- =====================================================

USE food_rescue;

-- =====================================================
-- TEST SET 1: Food safety, scheduling, line protection, feedback
-- I ran this set on 11/24/2026 and every result matched the expected one.
-- =====================================================

-- Setup
INSERT INTO donor (donor_name, donor_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Donor', 'Grocery', 'Test Contact', '555-0100', 'test.donor@example.com',
        '1 Test St', 'Valhalla', 'NY', '10595');
SET @donor = LAST_INSERT_ID();

INSERT INTO volunteer (volunteer_first_name, volunteer_last_name) VALUES ('Test', 'Volunteer');
SET @vol = LAST_INSERT_ID();

INSERT INTO pickup (donor_id, volunteer_id, pickup_date, pickup_status)
VALUES (@donor, @vol, NOW(), 'Completed');
SET @pick = LAST_INSERT_ID();

INSERT INTO food_category (category_name) VALUES ('TEST Category');
SET @cat = LAST_INSERT_ID();

INSERT INTO food_item (pickup_id, category_id, food_name, quantity_received, unit, expiration_date)
VALUES (@pick, @cat, 'Test Apples', 10, 'pounds', DATE_ADD(CURDATE(), INTERVAL 7 DAY));
SET @food = LAST_INSERT_ID();

INSERT INTO recipient_organization (org_name, org_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Pantry', 'Food Pantry', 'Test Contact', '555-0200', 'test.pantry@example.com',
        '2 Test St', 'Valhalla', 'NY', '10595');
SET @rec = LAST_INSERT_ID();

INSERT INTO recipient_organization (org_name, org_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Shelter', 'Shelter', 'Test Contact', '555-0300', 'test.shelter@example.com',
        '3 Test St', 'Valhalla', 'NY', '10595');
SET @rec2 = LAST_INSERT_ID();

INSERT INTO user_role (full_name, email, password, role)
VALUES ('Test Coordinator', 'test.coordinator@example.com', 'test', 'Coordinator');
SET @coord = LAST_INSERT_ID();

INSERT INTO donation (recipient_id) VALUES (@rec);
SET @d = LAST_INSERT_ID();

SELECT @donor, @vol, @pick, @cat, @food, @rec, @rec2, @coord, @d;

-- Test 0: food still Withheld -> rejected
INSERT INTO donation_detail (donation_id, food_id, quantity) VALUES (@d, @food, 2);
-- Expected: "This food item is not Available for distribution"

-- Inspection, then Coordinator release
INSERT INTO safety_check (food_id, volunteer_id, conditions) VALUES (@food, @vol, 'Good');
CALL sp_resolve_food_safety(@food, @coord, 'Release', 'Test approval');
SELECT distribution_status FROM food_item WHERE food_id = @food;    -- Available

INSERT INTO donation_detail (donation_id, food_id, quantity) VALUES (@d, @food, 2);
SET @line = LAST_INSERT_ID();                                        -- accepted

-- Test A: later failed inspection -> food Withheld -> scheduling rejected
INSERT INTO safety_check (food_id, volunteer_id, conditions) VALUES (@food, @vol, 'Spoiled');
SELECT distribution_status FROM food_item WHERE food_id = @food;    -- Withheld
UPDATE donation SET donation_status = 'Scheduled' WHERE donation_id = @d;
-- Expected: "Every food item must be Available before the donation can be Scheduled"

-- Test B: re-inspection and re-release -> scheduling accepted
INSERT INTO safety_check (food_id, volunteer_id, conditions) VALUES (@food, @vol, 'Good');
CALL sp_resolve_food_safety(@food, @coord, 'Release', 'Re-inspected');
UPDATE donation SET donation_status = 'Scheduled' WHERE donation_id = @d;

-- Test C: delete the only line of a Scheduled donation -> rejected
DELETE FROM donation_detail WHERE donation_detail_id = @line;
-- Expected: "A Scheduled donation must keep at least one food line"

-- Test D: move a line to another donation -> rejected
INSERT INTO donation (recipient_id) VALUES (@rec);
SET @d2 = LAST_INSERT_ID();
UPDATE donation_detail SET donation_id = @d2 WHERE donation_detail_id = @line;
-- Expected: "Only the quantity of a food line can be changed..."

-- Test E: Pending donation marked Delivered -> rejected
UPDATE donation SET donation_status = 'Delivered' WHERE donation_id = @d2;
-- Expected: "Only a Scheduled donation can be marked Delivered"

-- Test F: feedback from a different recipient -> rejected
INSERT INTO feedback (recipient_id, donation_id, rating) VALUES (@rec2, @d, 4);
-- Expected: "Feedback recipient does not match the donation recipient"

-- Test G: rating outside 1-5 -> rejected
INSERT INTO feedback (recipient_id, donation_id, rating) VALUES (@rec, @d, 7);
-- Expected: "Check constraint 'chk_feedback_rating' is violated."

-- Test H: valid feedback -> accepted
INSERT INTO feedback (recipient_id, donation_id, rating, comments) VALUES (@rec, @d, 5, 'Test');

-- Cleanup (by name, works even if variables are lost)
DELETE FROM feedback WHERE recipient_id IN
    (SELECT recipient_id FROM recipient_organization WHERE org_name LIKE 'TEST%');
DELETE FROM donation WHERE recipient_id IN
    (SELECT recipient_id FROM recipient_organization WHERE org_name LIKE 'TEST%');
DELETE FROM food_safety_decision WHERE food_id IN
    (SELECT food_id FROM food_item WHERE food_name = 'Test Apples');
DELETE FROM safety_check WHERE food_id IN
    (SELECT food_id FROM food_item WHERE food_name = 'Test Apples');
DELETE FROM food_item     WHERE food_name = 'Test Apples';
DELETE FROM food_category WHERE category_name = 'TEST Category';
DELETE FROM pickup WHERE donor_id IN
    (SELECT donor_id FROM donor WHERE donor_name = 'TEST Donor');
DELETE FROM volunteer WHERE volunteer_first_name = 'Test' AND volunteer_last_name = 'Volunteer';
DELETE FROM donor     WHERE donor_name = 'TEST Donor';
DELETE FROM recipient_organization WHERE org_name LIKE 'TEST%';
DELETE FROM user_role WHERE email = 'test.coordinator@example.com';

-- =====================================================
-- TEST SET 2: Cancelled donations are final
-- I added this set after the instructor's feedback on 11/25 and ran it
-- the same day; every result matched. It uses the existing sample data
-- (Apples, Hope Shelter).
-- =====================================================

SELECT food_id INTO @apples FROM food_item
WHERE food_name = 'Apples' AND distribution_status = 'Available' LIMIT 1;
SELECT recipient_id INTO @rec FROM recipient_organization WHERE org_name = 'Hope Shelter';
SELECT @apples, @rec;

INSERT INTO donation (recipient_id) VALUES (@rec);
SET @d = LAST_INSERT_ID();
INSERT INTO donation_detail (donation_id, food_id, quantity) VALUES (@d, @apples, 2);
SET @line = LAST_INSERT_ID();

UPDATE donation SET donation_status = 'Cancelled' WHERE donation_id = @d;   -- accepted

-- Test 1: Cancelled -> Pending -> rejected
UPDATE donation SET donation_status = 'Pending' WHERE donation_id = @d;
-- Test 2: Cancelled -> Scheduled -> rejected
UPDATE donation SET donation_status = 'Scheduled' WHERE donation_id = @d;
-- Expected for both: "A Cancelled or Delivered donation cannot change status"

-- Test 3: add a line to a cancelled donation -> rejected
INSERT INTO donation_detail (donation_id, food_id, quantity) VALUES (@d, @apples, 1);

-- Test 4: change quantity on a cancelled donation -> rejected
UPDATE donation_detail SET quantity = 50 WHERE donation_detail_id = @line;
-- Expected: "Cannot change lines on a Delivered or Cancelled donation"

-- Test 5: cancelled quantity is excluded from the allocated total
SELECT f.food_name, f.quantity_received,
       COALESCE(SUM(CASE WHEN d.donation_status <> 'Cancelled' THEN dd.quantity END), 0) AS allocated,
       COALESCE(SUM(CASE WHEN d.donation_status =  'Cancelled' THEN dd.quantity END), 0) AS cancelled
FROM food_item f
LEFT JOIN donation_detail dd ON dd.food_id = f.food_id
LEFT JOIN donation d ON d.donation_id = dd.donation_id
WHERE f.food_id = @apples
GROUP BY f.food_id, f.food_name, f.quantity_received;

-- Cleanup
DELETE FROM donation WHERE donation_id = @d;
SELECT COUNT(*) AS leftover FROM donation WHERE donation_id = @d;           -- 0

-- =====================================================
-- TEST SET 3: Full end-to-end sequence
-- The instructor asked for a test of the whole workflow, so I followed
-- one food item from start to finish: received as Withheld -> inspected
-- -> released by a Coordinator -> put on a donation -> scheduled on a
-- staffed delivery -> a later failed inspection blocks completion, and
-- the delivery and donation fail together -> re-inspected and released
-- -> delivered, with both succeeding together -> feedback from the
-- right recipient accepted, from the wrong one rejected.
-- All 13 checks passed on 11/25/2026.
-- =====================================================

-- ---------- Step 0: remove leftovers from any earlier test run ----------
UPDATE delivery SET delivery_status = 'Cancelled'
WHERE delivery_id IN (SELECT delivery_id FROM (
    SELECT d.delivery_id FROM donation d
    JOIN recipient_organization r ON r.recipient_id = d.recipient_id
    WHERE r.org_name LIKE 'TEST%' AND d.delivery_id IS NOT NULL) x);
DELETE FROM feedback WHERE recipient_id IN
    (SELECT recipient_id FROM recipient_organization WHERE org_name LIKE 'TEST%');
DELETE FROM donation WHERE recipient_id IN
    (SELECT recipient_id FROM recipient_organization WHERE org_name LIKE 'TEST%');
DELETE FROM delivery_assignment WHERE volunteer_id IN
    (SELECT volunteer_id FROM volunteer WHERE volunteer_first_name = 'Test' AND volunteer_last_name = 'Volunteer');
DELETE FROM food_safety_decision WHERE food_id IN
    (SELECT food_id FROM food_item WHERE food_name = 'Test Apples');
DELETE FROM safety_check WHERE food_id IN
    (SELECT food_id FROM food_item WHERE food_name = 'Test Apples');
DELETE FROM food_item     WHERE food_name = 'Test Apples';
DELETE FROM food_category WHERE category_name = 'TEST Category';
DELETE FROM pickup WHERE donor_id IN
    (SELECT donor_id FROM donor WHERE donor_name = 'TEST Donor');
DELETE FROM volunteer WHERE volunteer_first_name = 'Test' AND volunteer_last_name = 'Volunteer';
DELETE FROM donor     WHERE donor_name = 'TEST Donor';
DELETE FROM recipient_organization WHERE org_name LIKE 'TEST%';
DELETE FROM user_role WHERE email = 'test.coordinator@example.com';

-- ---------- Step 1: receive food (starts Withheld) ----------
INSERT INTO donor (donor_name, donor_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Donor', 'Grocery', 'Test Contact', '555-0100', 'test.donor@example.com',
        '1 Test St', 'Valhalla', 'NY', '10595');
SET @donor = LAST_INSERT_ID();

INSERT INTO volunteer (volunteer_first_name, volunteer_last_name) VALUES ('Test', 'Volunteer');
SET @vol = LAST_INSERT_ID();

INSERT INTO pickup (donor_id, volunteer_id, pickup_date, pickup_status)
VALUES (@donor, @vol, NOW(), 'Completed');
SET @pick = LAST_INSERT_ID();

INSERT INTO food_category (category_name) VALUES ('TEST Category');
SET @cat = LAST_INSERT_ID();

INSERT INTO food_item (pickup_id, category_id, food_name, quantity_received, unit, expiration_date)
VALUES (@pick, @cat, 'Test Apples', 10, 'pounds', DATE_ADD(CURDATE(), INTERVAL 7 DAY));
SET @food = LAST_INSERT_ID();

SELECT distribution_status FROM food_item WHERE food_id = @food;
-- CHECK 1: Withheld

-- ---------- Step 2: recipients and coordinator ----------
INSERT INTO recipient_organization (org_name, org_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Pantry', 'Food Pantry', 'Test Contact', '555-0200', 'test.pantry@example.com',
        '2 Test St', 'Valhalla', 'NY', '10595');
SET @rec = LAST_INSERT_ID();

INSERT INTO recipient_organization (org_name, org_type, contact_name, phone, email, street, city, state, zip_code)
VALUES ('TEST Shelter', 'Shelter', 'Test Contact', '555-0300', 'test.shelter@example.com',
        '3 Test St', 'Valhalla', 'NY', '10595');
SET @rec2 = LAST_INSERT_ID();

INSERT INTO user_role (full_name, email, password, role)
VALUES ('Test Coordinator', 'test.coordinator@example.com', 'test', 'Coordinator');
SET @coord = LAST_INSERT_ID();

SELECT @donor, @vol, @pick, @cat, @food, @rec, @rec2, @coord;   -- all numbers

-- ---------- Step 3: inspection and authorized release ----------
INSERT INTO safety_check (food_id, volunteer_id, conditions, notes)
VALUES (@food, @vol, 'Good', 'Initial inspection');
SELECT distribution_status FROM food_item WHERE food_id = @food;
-- CHECK 2: still Withheld (an inspection alone does not release food)

CALL sp_resolve_food_safety(@food, @coord, 'Release', 'Passed inspection');
SELECT distribution_status FROM food_item WHERE food_id = @food;
-- CHECK 3: Available
SELECT decision, decided_by FROM food_safety_decision WHERE food_id = @food;
-- CHECK 4: one Release row by the coordinator (audit trail)

-- ---------- Step 4: donation with a line, then Scheduled ----------
INSERT INTO donation (recipient_id) VALUES (@rec);
SET @d = LAST_INSERT_ID();
INSERT INTO donation_detail (donation_id, food_id, quantity) VALUES (@d, @food, 2);
UPDATE donation SET donation_status = 'Scheduled' WHERE donation_id = @d;

-- ---------- Step 5: staffed delivery, Scheduled, carrying the donation ----------
INSERT INTO delivery (delivery_status) VALUES ('Pending');
SET @del = LAST_INSERT_ID();
INSERT INTO delivery_assignment (delivery_id, volunteer_id, assignment_role)
VALUES (@del, @vol, 'Driver');
UPDATE delivery SET delivery_status = 'Scheduled',
       scheduled_delivery_date = DATE_ADD(NOW(), INTERVAL 1 DAY)
WHERE delivery_id = @del;
UPDATE donation SET delivery_id = @del WHERE donation_id = @d;

SELECT (SELECT delivery_status FROM delivery WHERE delivery_id = @del)  AS delivery,
       (SELECT donation_status FROM donation WHERE donation_id = @d)    AS donation,
       (SELECT distribution_status FROM food_item WHERE food_id = @food) AS food;
-- CHECK 5: Scheduled | Scheduled | Available

-- ---------- Step 6: later inspection fails -> completion blocked ----------
INSERT INTO safety_check (food_id, volunteer_id, conditions, notes)
VALUES (@food, @vol, 'Spoiled', 'Found spoiled before delivery');
SELECT distribution_status FROM food_item WHERE food_id = @food;
-- CHECK 6: Withheld

UPDATE delivery SET delivery_status = 'Delivered', actual_delivery_date = NOW()
WHERE delivery_id = @del;
-- CHECK 7: rejected: "A food item on this donation is no longer Available, so it cannot be delivered"

SELECT (SELECT delivery_status FROM delivery WHERE delivery_id = @del) AS delivery,
       (SELECT donation_status FROM donation WHERE donation_id = @d)   AS donation;
-- CHECK 8: Scheduled | Scheduled  (failed together, nothing half-done)

-- ---------- Step 7: re-inspect, re-release, complete delivery ----------
INSERT INTO safety_check (food_id, volunteer_id, conditions, notes)
VALUES (@food, @vol, 'Good', 'Re-inspected');
CALL sp_resolve_food_safety(@food, @coord, 'Release', 'Re-inspected and released');

UPDATE delivery SET delivery_status = 'Delivered', actual_delivery_date = NOW()
WHERE delivery_id = @del;

SELECT (SELECT delivery_status FROM delivery WHERE delivery_id = @del) AS delivery,
       (SELECT donation_status FROM donation WHERE donation_id = @d)   AS donation;
-- CHECK 9: Delivered | Delivered  (succeeded together)

-- ---------- Step 8: recipient feedback ----------
INSERT INTO feedback (recipient_id, donation_id, reviewer_role, rating, comments)
VALUES (@rec2, @d, 'Quality Control Officer', 4, 'Wrong recipient test');
-- CHECK 10: rejected: "Feedback recipient does not match the donation recipient"

INSERT INTO feedback (recipient_id, donation_id, reviewer_role, rating, comments)
VALUES (@rec, @d, 'Quality Control Officer', 5, 'Fresh apples, on time');
-- CHECK 11: accepted

SELECT f.feedback_id, r.org_name, f.donation_id, f.rating, f.comments
FROM feedback f JOIN recipient_organization r ON r.recipient_id = f.recipient_id
WHERE f.donation_id = @d;
-- CHECK 12: one row, TEST Pantry, rating 5

-- ---------- Step 9: cleanup ----------
DELETE FROM feedback WHERE recipient_id IN (@rec, @rec2);
UPDATE delivery SET delivery_status = 'Cancelled' WHERE delivery_id = @del;
DELETE FROM donation            WHERE recipient_id IN (@rec, @rec2);
DELETE FROM delivery_assignment WHERE delivery_id = @del;
DELETE FROM delivery            WHERE delivery_id = @del;
DELETE FROM food_safety_decision WHERE food_id = @food;
DELETE FROM safety_check        WHERE food_id = @food;
DELETE FROM food_item           WHERE food_id = @food;
DELETE FROM food_category       WHERE category_id = @cat;
DELETE FROM pickup              WHERE pickup_id = @pick;
DELETE FROM volunteer           WHERE volunteer_id = @vol;
DELETE FROM donor               WHERE donor_id = @donor;
DELETE FROM recipient_organization WHERE recipient_id IN (@rec, @rec2);
DELETE FROM user_role           WHERE user_id = @coord;

SELECT (SELECT COUNT(*) FROM delivery WHERE delivery_id = @del)                       AS deliveries_left,
       (SELECT COUNT(*) FROM donation WHERE recipient_id IN (@rec, @rec2))            AS donations_left,
       (SELECT COUNT(*) FROM food_item WHERE food_id = @food)                         AS food_left,
       (SELECT COUNT(*) FROM recipient_organization WHERE org_name LIKE 'TEST%')      AS test_recipients_left;
-- CHECK 13: 0 | 0 | 0 | 0
