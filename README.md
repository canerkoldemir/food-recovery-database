# Food Recovery Database
INFT-6015 Database Design and Management, Fall 2026, SUNY Empire State University  
Group 3: Angela George, Michael Connolly, Richard Asare, Rachel Mahar, Caner Koldemir

A MySQL database that tracks surplus food from donation to delivery: donors, pickups, food items, safety checks and coordinator decisions, donations to recipient organizations, deliveries, and recipient feedback. Business rules are enforced in the database with constraints, triggers and a stored procedure. A WordPress site with Ninja Forms is the front end.

## Stack
- Azure Database for MySQL Flexible Server 8.4 (schema `food_rescue`, SSL required)
- VS Code with the Database Client extension
- draw.io and DBML for the ERD (Crow's Foot notation)
- WordPress on Azure App Service, Ninja Forms, and the Food Rescue Connector plugin

## Repository layout
| Folder | Contents |
|---|---|
| `erd/` | Current ERD (14 tables, 16 foreign keys) as draw.io and DBML |
| `sql/<member>/` | Each member's tables, triggers, function, procedure and test scripts |
| `website/food-rescue-connector/` | WordPress plugin that sends Ninja Forms submissions to MySQL |
| `website/form_field_keys.pdf` | Field Key for every form field |
| `docs/` | Code documentation and final report |

## Tables
| Member | Tables |
|---|---|
| Angela George | DONOR, PICKUP |
| Michael Connolly | FOOD_CATEGORY, FOOD_ITEM |
| Richard Asare | VOLUNTEER, USER_ROLE, SAFETY_CHECK, FOOD_SAFETY_DECISION |
| Rachel Mahar | DELIVERY, DELIVERY_ASSIGNMENT |
| Caner Koldemir | DONATION, DONATION_DETAIL, RECIPIENT_ORGANIZATION, FEEDBACK |

## Build order
A foreign key can only reference a table that already exists, so the tables are created in this order:
1. DONOR, VOLUNTEER, FOOD_CATEGORY, USER_ROLE, RECIPIENT_ORGANIZATION
2. PICKUP
3. FOOD_ITEM
4. SAFETY_CHECK, FOOD_SAFETY_DECISION (after `fn_is_unsafe_condition`)
5. DELIVERY
6. DONATION, then DONATION_DETAIL
7. DELIVERY_ASSIGNMENT, FEEDBACK

Triggers are created after the tables they reference. The scripts document the live database on Azure; the tables already exist there, so the scripts should not be run against it again.

## Website connection
The plugin reads its connection from App Service environment variables (`FR_DB_HOST`, `FR_DB_NAME`, `FR_DB_USER`, `FR_DB_PASS`). The website login has only SELECT, INSERT, UPDATE and EXECUTE on `food_rescue`, so it cannot drop or alter tables. No passwords are stored in this repository.
