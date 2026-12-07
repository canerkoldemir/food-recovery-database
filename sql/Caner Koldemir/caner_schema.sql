-- =====================================================
-- caner_schema.sql
-- Caner Koldemir: RECIPIENT_ORGANIZATION, DONATION, DONATION_DETAIL, FEEDBACK
-- Matches the live food_rescue database (checked with SHOW CREATE on 12/07/2026).
--
-- Requires DELIVERY (Rachel) and FOOD_ITEM (Michael) to exist first.
-- =====================================================

USE food_rescue;

-- RECIPIENT_ORGANIZATION
CREATE TABLE recipient_organization (
    recipient_id   INT          NOT NULL AUTO_INCREMENT,
    org_name       VARCHAR(100) NOT NULL,
    org_type       VARCHAR(30)  NOT NULL,
    contact_name   VARCHAR(100) NOT NULL,
    phone          VARCHAR(20)  NOT NULL,
    email          VARCHAR(255) NOT NULL,
    street         VARCHAR(100) NOT NULL,
    city           VARCHAR(50)  NOT NULL,
    state          CHAR(2)      NOT NULL,
    zip_code       VARCHAR(10)  NOT NULL,
    CONSTRAINT pk_recipient PRIMARY KEY (recipient_id),
    CONSTRAINT uq_recipient_email UNIQUE (email),
    CONSTRAINT chk_recipient_name CHECK (CHAR_LENGTH(TRIM(org_name)) > 0),
    CONSTRAINT chk_recipient_type CHECK
        (org_type IN ('Food Bank', 'Food Pantry', 'Soup Kitchen',
                      'Shelter', 'Community Kitchen', 'Other'))
) ENGINE = InnoDB;


-- DONATION and DONATION_DETAIL
CREATE TABLE donation (
    donation_id      INT          NOT NULL AUTO_INCREMENT,
    recipient_id     INT          NOT NULL,
    delivery_id      INT          NULL,      -- NULL until placed on a delivery (trip)
    donation_date    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    donation_status  VARCHAR(20)  NOT NULL DEFAULT 'Pending',
    CONSTRAINT pk_donation PRIMARY KEY (donation_id),
    CONSTRAINT fk_donation_recipient FOREIGN KEY (recipient_id)
        REFERENCES recipient_organization (recipient_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_donation_delivery FOREIGN KEY (delivery_id)
        REFERENCES delivery (delivery_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT chk_donation_status CHECK
        (donation_status IN ('Pending', 'Scheduled', 'Delivered', 'Cancelled'))
) ENGINE = InnoDB;

CREATE INDEX idx_donation_recipient_date ON donation (recipient_id, donation_date);
CREATE INDEX idx_donation_delivery       ON donation (delivery_id);

CREATE TABLE donation_detail (
    donation_detail_id INT           NOT NULL AUTO_INCREMENT,
    donation_id        INT           NOT NULL,
    food_id            INT           NOT NULL,
    quantity           DECIMAL(10,2) NOT NULL,
    CONSTRAINT pk_donation_detail PRIMARY KEY (donation_detail_id),
    CONSTRAINT uq_donation_food UNIQUE (donation_id, food_id),
    CONSTRAINT fk_detail_donation FOREIGN KEY (donation_id)
        REFERENCES donation (donation_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_detail_food FOREIGN KEY (food_id)
        REFERENCES food_item (food_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT chk_detail_quantity CHECK (quantity > 0)
) ENGINE = InnoDB;

CREATE INDEX idx_detail_food ON donation_detail (food_id);

-- FEEDBACK
-- One donation can receive several feedback entries,
-- and general feedback (no donation) is allowed.
CREATE TABLE feedback (
    feedback_id     INT          NOT NULL AUTO_INCREMENT,
    recipient_id    INT          NOT NULL,
    donation_id     INT          NULL,      -- NULL for general feedback
    reviewer_role   VARCHAR(50)  NULL,      -- e.g. Quality Control Officer
    rating          TINYINT      NOT NULL,
    comments        TEXT         NULL,
    feedback_date   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_feedback PRIMARY KEY (feedback_id),
    CONSTRAINT fk_feedback_recipient FOREIGN KEY (recipient_id)
        REFERENCES recipient_organization (recipient_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_feedback_donation FOREIGN KEY (donation_id)
        REFERENCES donation (donation_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT chk_feedback_rating CHECK (rating BETWEEN 1 AND 5)
) ENGINE = InnoDB;

CREATE INDEX idx_feedback_recipient_date ON feedback (recipient_id, feedback_date);

-- =====================================================
-- Triggers
-- =====================================================

DELIMITER $$

-- A new donation must start as Pending (a draft with no lines yet)
CREATE TRIGGER trg_donation_insert_pending
BEFORE INSERT ON donation
FOR EACH ROW
BEGIN
    IF NEW.donation_status <> 'Pending' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'A new donation must start as Pending';
    END IF;
END$$

-- Status rules:
--   Cancelled and Delivered are final.
--   Scheduled requires at least one line and all food Available.
--   Delivered requires Scheduled, and all food still Available.
CREATE TRIGGER trg_donation_require_detail
BEFORE UPDATE ON donation
FOR EACH ROW
BEGIN
    IF OLD.donation_status IN ('Cancelled', 'Delivered')
       AND NEW.donation_status <> OLD.donation_status THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'A Cancelled or Delivered donation cannot change status';
    END IF;

    IF NEW.donation_status = 'Scheduled' AND OLD.donation_status <> 'Scheduled' THEN
        IF NOT EXISTS (SELECT 1 FROM donation_detail
                       WHERE donation_id = NEW.donation_id) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A donation needs at least one food line before it can be Scheduled';
        END IF;

        IF EXISTS (SELECT 1 FROM donation_detail dd
                   JOIN food_item f ON f.food_id = dd.food_id
                   WHERE dd.donation_id = NEW.donation_id
                     AND f.distribution_status <> 'Available') THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Every food item must be Available before the donation can be Scheduled';
        END IF;
    END IF;

    IF NEW.donation_status = 'Delivered' AND OLD.donation_status <> 'Delivered' THEN
        IF OLD.donation_status <> 'Scheduled' THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Only a Scheduled donation can be marked Delivered';
        END IF;

        IF EXISTS (SELECT 1 FROM donation_detail dd
                   JOIN food_item f ON f.food_id = dd.food_id
                   WHERE dd.donation_id = NEW.donation_id
                     AND f.distribution_status <> 'Available') THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A food item on this donation is no longer Available, so it cannot be delivered';
        END IF;
    END IF;
END$$

-- Checks when a food line is added: donation status, expiration,
-- distribution status, and available quantity
CREATE TRIGGER trg_detail_validate_insert
BEFORE INSERT ON donation_detail
FOR EACH ROW
BEGIN
    DECLARE v_status    VARCHAR(20);
    DECLARE v_ddate     DATETIME;
    DECLARE v_received  DECIMAL(10,2);
    DECLARE v_exp       DATE;
    DECLARE v_dist      VARCHAR(20);
    DECLARE v_allocated DECIMAL(10,2);

    SELECT donation_status, donation_date INTO v_status, v_ddate
    FROM donation WHERE donation_id = NEW.donation_id;
    IF v_status IN ('Delivered', 'Cancelled') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot add lines to a Delivered or Cancelled donation';
    END IF;

    SELECT quantity_received, expiration_date, distribution_status
      INTO v_received, v_exp, v_dist
    FROM food_item WHERE food_id = NEW.food_id;

    IF v_exp IS NOT NULL AND v_exp < DATE(v_ddate) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'This food item expires before the donation date';
    END IF;

    IF v_dist <> 'Available' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'This food item is not Available for distribution';
    END IF;

    SELECT COALESCE(SUM(dd.quantity), 0) INTO v_allocated
    FROM donation_detail dd
    JOIN donation d ON d.donation_id = dd.donation_id
    WHERE dd.food_id = NEW.food_id
      AND d.donation_status <> 'Cancelled';
    IF v_allocated + NEW.quantity > v_received THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Quantity exceeds the amount still available for this food item';
    END IF;
END$$

-- Checks when a food line is changed: only the quantity may change,
-- and the total allocated cannot exceed the amount received
CREATE TRIGGER trg_detail_validate_update
BEFORE UPDATE ON donation_detail
FOR EACH ROW
BEGIN
    DECLARE v_status    VARCHAR(20);
    DECLARE v_received  DECIMAL(10,2);
    DECLARE v_allocated DECIMAL(10,2);

    IF NEW.donation_id <> OLD.donation_id OR NEW.food_id <> OLD.food_id THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Only the quantity of a food line can be changed; delete and re-add the line instead';
    END IF;

    SELECT donation_status INTO v_status
    FROM donation WHERE donation_id = NEW.donation_id;
    IF v_status IN ('Delivered', 'Cancelled') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot change lines on a Delivered or Cancelled donation';
    END IF;

    SELECT quantity_received INTO v_received
    FROM food_item WHERE food_id = NEW.food_id;

    SELECT COALESCE(SUM(dd.quantity), 0) INTO v_allocated
    FROM donation_detail dd
    JOIN donation d ON d.donation_id = dd.donation_id
    WHERE dd.food_id = NEW.food_id
      AND d.donation_status <> 'Cancelled'
      AND dd.donation_detail_id <> OLD.donation_detail_id;
    IF v_allocated + NEW.quantity > v_received THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Quantity exceeds the amount still available for this food item';
    END IF;
END$$

-- A Scheduled donation must keep at least one line,
-- and lines cannot be removed from a Delivered donation
CREATE TRIGGER trg_detail_protect_delete
BEFORE DELETE ON donation_detail
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(20);
    DECLARE v_lines  INT;

    SELECT donation_status INTO v_status
    FROM donation WHERE donation_id = OLD.donation_id;

    IF v_status = 'Delivered' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot remove lines from a Delivered donation';
    END IF;

    IF v_status = 'Scheduled' THEN
        SELECT COUNT(*) INTO v_lines
        FROM donation_detail WHERE donation_id = OLD.donation_id;
        IF v_lines <= 1 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A Scheduled donation must keep at least one food line';
        END IF;
    END IF;
END$$

-- Feedback tied to a donation must come from that donation's recipient
CREATE TRIGGER trg_feedback_match_insert
BEFORE INSERT ON feedback
FOR EACH ROW
BEGIN
    IF NEW.donation_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM donation
                       WHERE donation_id = NEW.donation_id
                         AND recipient_id = NEW.recipient_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Feedback recipient does not match the donation recipient';
    END IF;
END$$

CREATE TRIGGER trg_feedback_match_update
BEFORE UPDATE ON feedback
FOR EACH ROW
BEGIN
    IF NEW.donation_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM donation
                       WHERE donation_id = NEW.donation_id
                         AND recipient_id = NEW.recipient_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Feedback recipient does not match the donation recipient';
    END IF;
END$$

DELIMITER ;
