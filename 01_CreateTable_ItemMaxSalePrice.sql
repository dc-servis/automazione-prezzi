-- =====================================================================
-- 01_CreateTable_ItemMaxSalePrice.sql
-- Database : DrGiorgini_Logistica (192.168.10.31)
-- Includes : ItemMaxSalePrice  (current max price per item)
--            ItemMaxSalePriceHistory (full audit log of every change)
-- Purpose  : Stores the maximum (highest) sale price observed for each
--            Item No_ from NAV Item Ledger Entries with
--            Reason Code = 'VENDITA'.
-- =====================================================================

USE [DrGiorgini_Logistica];
GO

IF OBJECT_ID('dbo.ItemMaxSalePrice', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[ItemMaxSalePrice]
    (
        -- Business Central / NAV item code
        [Item No_]        NVARCHAR(50)   NOT NULL,

        -- Highest unit sale price observed so far (Sales Amount / |Quantity|)
        [Max Sale Price]  DECIMAL(18, 4) NOT NULL,

        -- Posting date of the ILE entry that produced the max price
        [Last Sale Date]  DATE           NOT NULL,

        -- Timestamp of the last write to this row (UTC)
        [Last Updated]    DATETIME2(0)   NOT NULL
            CONSTRAINT DF_ItemMaxSalePrice_LastUpdated DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_ItemMaxSalePrice PRIMARY KEY CLUSTERED ([Item No_] ASC)
    );

    PRINT 'Table [dbo].[ItemMaxSalePrice] created successfully.';
END
ELSE
BEGIN
    PRINT 'Table [dbo].[ItemMaxSalePrice] already exists — no action taken.';
END
GO

-- =====================================================================
-- History / audit table – one row per price-change event
-- =====================================================================

IF OBJECT_ID('dbo.ItemMaxSalePriceHistory', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[ItemMaxSalePriceHistory]
    (
        -- Surrogate PK
        [Id]             BIGINT         NOT NULL IDENTITY(1,1)
            CONSTRAINT PK_ItemMaxSalePriceHistory PRIMARY KEY CLUSTERED,

        -- The item that changed
        [Item No_]       NVARCHAR(50)   NOT NULL,

        -- Price before this event (NULL = first-ever record for this item)
        [Old Price]      DECIMAL(18, 4) NULL,

        -- Price after this event
        [New Price]      DECIMAL(18, 4) NOT NULL,

        -- Posting date of the ILE entry that triggered the change
        [Sale Date]      DATE           NOT NULL,

        -- Whether this row is the very first insert for the item
        [Is New Item]    BIT            NOT NULL DEFAULT 0,

        -- When the stored procedure wrote this row (UTC)
        [Changed At]     DATETIME2(0)   NOT NULL
            CONSTRAINT DF_ItemMaxSalePriceHistory_ChangedAt DEFAULT SYSUTCDATETIME()
    );

    -- Index to quickly retrieve history for a specific item
    CREATE NONCLUSTERED INDEX IX_ItemMaxSalePriceHistory_ItemNo
        ON [dbo].[ItemMaxSalePriceHistory] ([Item No_] ASC)
        INCLUDE ([Changed At]);

    PRINT 'Table [dbo].[ItemMaxSalePriceHistory] created successfully.';
END
ELSE
BEGIN
    PRINT 'Table [dbo].[ItemMaxSalePriceHistory] already exists — no action taken.';
END
GO
