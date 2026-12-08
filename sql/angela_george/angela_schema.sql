-- Angela George: schema as it exists in food_rescue (Azure MySQL 8.4)
-- Exported from the live database with SHOW CREATE on 12/07/2026 and formatted for reading.
-- Objects: DONOR, PICKUP. pickup references volunteer (Richard), so VOLUNTEER must exist first.
-- The tables already exist on Azure: this file documents them; do not run it against the live database.

USE food_rescue;

-- DONOR
CREATE TABLE `donor` (
    `donor_id` int NOT NULL AUTO_INCREMENT,
    `donor_name` varchar(100) NOT NULL,
    `donor_type` varchar(20) NOT NULL,
    `contact_name` varchar(100) NOT NULL,
    `phone` varchar(20) NOT NULL,
    `email` varchar(255) NOT NULL,
    `street` varchar(100) NOT NULL,
    `city` varchar(50) NOT NULL,
    `state` char(2) NOT NULL,
    `zip_code` varchar(10) NOT NULL,
    PRIMARY KEY (`donor_id`),
    UNIQUE KEY `uq_donor_email` (`email`),
    CONSTRAINT `chk_donor_type` CHECK ((`donor_type` in ('Grocery','Restaurant','Farm','Bakery','Wholesaler')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- PICKUP
CREATE TABLE `pickup` (
    `pickup_id` int NOT NULL AUTO_INCREMENT,
    `donor_id` int NOT NULL,
    `volunteer_id` int NOT NULL,
    `pickup_date` datetime NOT NULL,
    `pickup_status` varchar(20) NOT NULL,
    PRIMARY KEY (`pickup_id`),
    KEY `fk_pickup_donor` (`donor_id`),
    KEY `fk_pickup_volunteer` (`volunteer_id`),
    CONSTRAINT `fk_pickup_donor` FOREIGN KEY (`donor_id`) REFERENCES `donor` (`donor_id`) ON DELETE CASCADE,
    CONSTRAINT `fk_pickup_volunteer` FOREIGN KEY (`volunteer_id`) REFERENCES `volunteer` (`volunteer_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT `chk_pickup_status` CHECK ((`pickup_status` in ('Scheduled','Completed','Cancelled')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
