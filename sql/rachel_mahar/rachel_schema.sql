-- Rachel Mahar: schema as it exists in food_rescue (Azure MySQL 8.4)
-- Exported from the live database with SHOW CREATE on 12/07/2026 and formatted for reading.
-- Objects: DELIVERY, DELIVERY_ASSIGNMENT. The triggers on delivery update donation (Caner), so DONATION must exist first.
-- The tables already exist on Azure: this file documents them; do not run it against the live database.

USE food_rescue;

-- DELIVERY
CREATE TABLE `delivery` (
    `delivery_id` int NOT NULL AUTO_INCREMENT,
    `scheduled_delivery_date` date DEFAULT NULL,
    `actual_delivery_date` datetime DEFAULT NULL,
    `delivery_status` varchar(20) NOT NULL DEFAULT 'Pending',
    `delivery_notes` text,
    PRIMARY KEY (`delivery_id`),
    CONSTRAINT `chk_delivery_dates` CHECK ((((`delivery_status` not in ('Scheduled','In Transit')) or (`scheduled_delivery_date` is not null)) and ((`delivery_status` <> 'Delivered') or (`actual_delivery_date` is not null)))),
    CONSTRAINT `chk_delivery_status` CHECK ((`delivery_status` in ('Pending','Scheduled','In Transit','Delivered','Cancelled')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- DELIVERY_ASSIGNMENT
CREATE TABLE `delivery_assignment` (
    `assignment_id` int NOT NULL AUTO_INCREMENT,
    `delivery_id` int NOT NULL,
    `volunteer_id` int NOT NULL,
    `assignment_role` varchar(30) NOT NULL,
    PRIMARY KEY (`assignment_id`),
    UNIQUE KEY `uq_delivery_assignment` (`delivery_id`,`volunteer_id`),
    KEY `fk_assignment_volunteer` (`volunteer_id`),
    CONSTRAINT `fk_assignment_delivery` FOREIGN KEY (`delivery_id`) REFERENCES `delivery` (`delivery_id`),
    CONSTRAINT `fk_assignment_volunteer` FOREIGN KEY (`volunteer_id`) REFERENCES `volunteer` (`volunteer_id`),
    CONSTRAINT `chk_assignment_role` CHECK ((`assignment_role` in ('Driver','Helper')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

DELIMITER $$

-- Trigger on delivery
CREATE TRIGGER trg_delivery_check_cancelled BEFORE UPDATE ON delivery
FOR EACH ROW
BEGIN
    IF NEW.delivery_status = 'Delivered' AND EXISTS (SELECT 1 FROM donation WHERE delivery_id = NEW.delivery_id AND donation_status = 'Cancelled') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot deliver a cancelled donation';
    END IF;
END$$

-- Trigger on delivery
CREATE TRIGGER trg_delivery_require_assignment BEFORE UPDATE ON delivery
FOR EACH ROW
BEGIN
    IF NEW.delivery_status = 'Scheduled' AND NOT EXISTS ( SELECT 1 FROM delivery_assignment WHERE delivery_id = NEW.delivery_id ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A volunteer must be assigned before scheduling a delivery';
    END IF;
END$$

-- Trigger on delivery
CREATE TRIGGER trg_delivery_update_donation AFTER UPDATE ON delivery
FOR EACH ROW
BEGIN
    IF NEW.delivery_status = 'Delivered' AND OLD.delivery_status <> 'Delivered' THEN
        UPDATE donation SET donation_status = 'Delivered' WHERE delivery_id = NEW.delivery_id AND donation_status <> 'Cancelled';
    END IF;
END$$

-- Trigger on delivery
CREATE TRIGGER trg_delivery_validate_insert BEFORE INSERT ON delivery
FOR EACH ROW
BEGIN
    IF NEW.delivery_status IN ( 'Scheduled', 'In Transit', 'Delivered' ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'New deliveries must start as Pending or Cancelled';
    END IF;
END$$

DELIMITER ;
