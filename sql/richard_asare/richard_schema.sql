-- Richard Asare: schema as it exists in food_rescue (Azure MySQL 8.4)
-- Exported from the live database with SHOW CREATE on 12/07/2026 and formatted for reading.
-- 12/07/2026: fn_is_unsafe_condition updated to treat EXPIRED as unsafe (matches the conditions CHECK).
-- Objects: VOLUNTEER, USER_ROLE, SAFETY_CHECK, FOOD_SAFETY_DECISION, fn_is_unsafe_condition, sp_resolve_food_safety. safety_check and food_safety_decision reference food_item (Michael).
-- The tables already exist on Azure: this file documents them; do not run it against the live database.

USE food_rescue;

-- VOLUNTEER
CREATE TABLE `volunteer` (
    `volunteer_id` int NOT NULL AUTO_INCREMENT,
    `volunteer_first_name` varchar(50) NOT NULL,
    `volunteer_last_name` varchar(50) NOT NULL,
    `phone` varchar(20) DEFAULT NULL,
    `email` varchar(100) DEFAULT NULL,
    PRIMARY KEY (`volunteer_id`),
    UNIQUE KEY `email` (`email`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- USER_ROLE
CREATE TABLE `user_role` (
    `user_id` int NOT NULL AUTO_INCREMENT,
    `full_name` varchar(100) NOT NULL,
    `email` varchar(100) NOT NULL,
    `password` varchar(255) NOT NULL,
    `role` enum('Admin','Coordinator','Volunteer') NOT NULL,
    `phone` varchar(20) DEFAULT NULL,
    `status` enum('Active','Inactive') DEFAULT 'Active',
    `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`user_id`),
    UNIQUE KEY `email` (`email`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- SAFETY_CHECK
CREATE TABLE `safety_check` (
    `check_id` int NOT NULL AUTO_INCREMENT,
    `food_id` int NOT NULL,
    `volunteer_id` int NOT NULL,
    `check_date` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `conditions` varchar(50) NOT NULL,
    `notes` text,
    PRIMARY KEY (`check_id`),
    KEY `idx_safety_food` (`food_id`),
    KEY `idx_safety_volunteer` (`volunteer_id`),
    KEY `idx_safety_check_date` (`check_date`),
    CONSTRAINT `fk_safety_food` FOREIGN KEY (`food_id`) REFERENCES `food_item` (`food_id`),
    CONSTRAINT `fk_safety_volunteer` FOREIGN KEY (`volunteer_id`) REFERENCES `volunteer` (`volunteer_id`),
    CONSTRAINT `chk_food_condition` CHECK ((`conditions` in ('Good','Damaged','Spoiled','Expired','Requires Further Inspection')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- FOOD_SAFETY_DECISION
CREATE TABLE `food_safety_decision` (
    `decision_id` int NOT NULL AUTO_INCREMENT,
    `food_id` int NOT NULL,
    `decided_by` int NOT NULL,
    `decision` enum('Release','Discard','Withhold') NOT NULL,
    `decision_date` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `notes` text NOT NULL,
    PRIMARY KEY (`decision_id`),
    KEY `idx_decision_food` (`food_id`),
    KEY `idx_decided_by` (`decided_by`),
    CONSTRAINT `fk_decided_by` FOREIGN KEY (`decided_by`) REFERENCES `user_role` (`user_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT `fk_decision_food` FOREIGN KEY (`food_id`) REFERENCES `food_item` (`food_id`) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

DELIMITER $$

-- Function and procedure (food safety decision)
CREATE FUNCTION fn_is_unsafe_condition(p_condition VARCHAR(50))
RETURNS TINYINT(1)
NO SQL
DETERMINISTIC
BEGIN
    RETURN UPPER(TRIM(p_condition)) IN ('DAMAGED', 'SPOILED', 'EXPIRED', 'REQUIRES FURTHER INSPECTION');
END$$

CREATE PROCEDURE sp_resolve_food_safety(
    IN p_food_id    INT,
    IN p_decided_by INT,
    IN p_decision   VARCHAR(10),
    IN p_notes      TEXT
)
BEGIN
    DECLARE v_decided_by          INT DEFAULT 0;
    DECLARE v_latest_condition    VARCHAR(50) DEFAULT NULL;
    DECLARE v_food_exists         INT DEFAULT 0;
    -- DECLARE v_locked_food_id INT DEFAULT NULL;
    DECLARE v_safety_check_count  INT DEFAULT 0;
    DECLARE v_transaction_started BOOLEAN DEFAULT FALSE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        IF v_transaction_started = TRUE THEN
            ROLLBACK;
        END IF;
        RESIGNAL;
    END;

    -- Validate decision
    IF p_decision IS NULL OR TRIM(p_decision) NOT IN ('Release', 'Discard', 'Withhold') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid food safety decision';
    END IF;

    -- Validate decision notes
    IF p_notes IS NULL OR TRIM(p_notes) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision notes are required';
    END IF;

    IF p_food_id IS NULL OR p_decided_by IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Food ID and coordinator ID are required';
    END IF;

    START TRANSACTION;
    SET v_transaction_started = TRUE;

    -- Check whether food exists
    SELECT COUNT(*) INTO v_food_exists FROM FOOD_ITEM WHERE food_id = p_food_id;
    IF v_food_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Food item does not exist';
    END IF;

    -- Lock the food record while processing the decision
    SELECT food_id FROM FOOD_ITEM WHERE food_id = p_food_id FOR UPDATE;

    -- Check whether the food item has undergone a safety inspection
    SELECT COUNT(*) INTO v_safety_check_count FROM SAFETY_CHECK WHERE food_id = p_food_id;
    IF v_safety_check_count = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Food item must undergo a safety check before a decision can be made';
    END IF;

    -- Retrieve the latest safety inspection
    SELECT conditions INTO v_latest_condition
    FROM SAFETY_CHECK
    WHERE food_id = p_food_id
    ORDER BY check_date DESC, check_id DESC
    LIMIT 1
    FOR UPDATE;

    -- Prevent release if the latest inspection is unsafe
    IF p_decision = 'Release' AND fn_is_unsafe_condition(v_latest_condition) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot release food because the latest safety inspection is unsafe';
    END IF;

    -- Check whether person is authorized
    SELECT COUNT(*) INTO v_decided_by
    FROM user_role
    WHERE user_id = p_decided_by AND status = 'Active' AND role = 'Coordinator';
    IF v_decided_by = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Person is not authorized';
    END IF;

    IF EXISTS (SELECT 1 FROM FOOD_ITEM WHERE food_id = p_food_id AND distribution_status = 'Discarded')
       AND p_decision != 'Discard' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Discarded food cannot be released or withheld again';
    END IF;

    -- Update food distribution status
    UPDATE FOOD_ITEM
    SET distribution_status = CASE
            WHEN p_decision = 'Release'  THEN 'Available'
            WHEN p_decision = 'Discard'  THEN 'Discarded'
            WHEN p_decision = 'Withhold' THEN 'Withheld'
        END
    WHERE food_id = p_food_id;

    -- Record authorized decision
    INSERT INTO FOOD_SAFETY_DECISION (food_id, decided_by, decision, notes)
    VALUES (p_food_id, p_decided_by, p_decision, p_notes);

    COMMIT;
    SET v_transaction_started = FALSE;
END$$

-- Trigger on safety_check
CREATE TRIGGER trg_update_food_distribution_status AFTER INSERT ON safety_check
FOR EACH ROW
BEGIN
    IF fn_is_unsafe_condition(NEW.conditions) THEN
        UPDATE FOOD_ITEM SET distribution_status = 'Withheld' WHERE food_id = NEW.food_id AND distribution_status != 'Discarded';
    END IF;
END$$

-- Trigger on safety_check
CREATE TRIGGER trg_withhold_updated_food AFTER UPDATE ON safety_check
FOR EACH ROW
BEGIN
    IF fn_is_unsafe_condition(NEW.conditions) THEN
        UPDATE FOOD_ITEM SET distribution_status = 'Withheld' WHERE food_id = NEW.food_id AND distribution_status != 'Discarded';
    END IF;
END$$

DELIMITER ;
