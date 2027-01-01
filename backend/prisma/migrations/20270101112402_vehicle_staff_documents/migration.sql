-- AlterTable
ALTER TABLE `Notification` MODIFY `type` ENUM('PROJECT_STARTING_SOON', 'DEADLINE_APPROACHING', 'PROJECT_OVERDUE', 'MATERIALS_PENDING', 'COMPLETION_CERTIFICATE_PENDING', 'INVOICE_SUBMISSION_PENDING', 'PAYMENT_DUE', 'PAYMENT_OVERDUE', 'RETENTION_DUE', 'PROJECT_ARCHIVED', 'TASK_ASSIGNED', 'PROJECT_ASSIGNED', 'NOTICE', 'DOCUMENT_EXPIRING', 'DOCUMENT_EXPIRED') NOT NULL;

-- AlterTable
ALTER TABLE `Setting` ADD COLUMN `documentWarningDays` INTEGER NOT NULL DEFAULT 30;

-- CreateTable
CREATE TABLE `Vehicle` (
    `id` VARCHAR(191) NOT NULL,
    `name` VARCHAR(191) NOT NULL,
    `plateNumber` VARCHAR(191) NOT NULL,
    `projectId` VARCHAR(191) NULL,
    `remarks` TEXT NULL,
    `createdAt` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updatedAt` DATETIME(3) NOT NULL,

    UNIQUE INDEX `Vehicle_plateNumber_key`(`plateNumber`),
    PRIMARY KEY (`id`)
) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- CreateTable
CREATE TABLE `ValidityDocument` (
    `id` VARCHAR(191) NOT NULL,
    `vehicleId` VARCHAR(191) NULL,
    `userId` VARCHAR(191) NULL,
    `type` ENUM('VEHICLE_REGISTRATION', 'VEHICLE_INSURANCE', 'VEHICLE_INSPECTION', 'VEHICLE_PERMIT', 'EMIRATES_ID', 'PASSPORT', 'RESIDENCE_VISA', 'LABOUR_CARD', 'DRIVING_LICENCE', 'MEDICAL_INSURANCE', 'SAFETY_CERTIFICATE', 'OTHER') NOT NULL,
    `title` VARCHAR(191) NULL,
    `number` VARCHAR(191) NULL,
    `issueDate` DATE NULL,
    `expiryDate` DATE NOT NULL,
    `remarks` TEXT NULL,
    `fileName` VARCHAR(191) NULL,
    `mimeType` VARCHAR(191) NULL,
    `size` INTEGER NULL,
    `storageKey` VARCHAR(191) NULL,
    `createdAt` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updatedAt` DATETIME(3) NOT NULL,

    UNIQUE INDEX `ValidityDocument_storageKey_key`(`storageKey`),
    INDEX `ValidityDocument_expiryDate_idx`(`expiryDate`),
    PRIMARY KEY (`id`)
) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- AddForeignKey
ALTER TABLE `Vehicle` ADD CONSTRAINT `Vehicle_projectId_fkey` FOREIGN KEY (`projectId`) REFERENCES `Project`(`id`) ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE `ValidityDocument` ADD CONSTRAINT `ValidityDocument_vehicleId_fkey` FOREIGN KEY (`vehicleId`) REFERENCES `Vehicle`(`id`) ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE `ValidityDocument` ADD CONSTRAINT `ValidityDocument_userId_fkey` FOREIGN KEY (`userId`) REFERENCES `User`(`id`) ON DELETE CASCADE ON UPDATE CASCADE;

-- Project Managers get the new privilege by default; the Main Admin can change it per role
INSERT INTO `RolePermission` (`role`, `permission`) VALUES ('MANAGER', 'MANAGE_DOCUMENTS');
