-- AlterTable
ALTER TABLE `User` MODIFY `role` ENUM('ADMIN', 'MANAGER', 'SUPERVISOR', 'ENGINEER', 'ACCOUNTS', 'EMPLOYEE') NOT NULL DEFAULT 'EMPLOYEE';

-- CreateTable
CREATE TABLE `RolePermission` (
    `role` ENUM('ADMIN', 'MANAGER', 'SUPERVISOR', 'ENGINEER', 'ACCOUNTS', 'EMPLOYEE') NOT NULL,
    `permission` VARCHAR(64) NOT NULL,

    PRIMARY KEY (`role`, `permission`)
) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Default privileges (same access as before they became editable; Engineer starts like Site Supervisor)
INSERT INTO `RolePermission` (`role`, `permission`) VALUES
  ('MANAGER', 'VIEW_ALL_PROJECTS'), ('MANAGER', 'MANAGE_PROJECTS'), ('MANAGER', 'MANAGE_CLIENTS'), ('MANAGER', 'RECORD_SITE'), ('MANAGER', 'VIEW_FINANCE'),
  ('SUPERVISOR', 'RECORD_SITE'),
  ('ENGINEER', 'RECORD_SITE'),
  ('ACCOUNTS', 'VIEW_ALL_PROJECTS'), ('ACCOUNTS', 'VIEW_FINANCE'), ('ACCOUNTS', 'MANAGE_FINANCE');
