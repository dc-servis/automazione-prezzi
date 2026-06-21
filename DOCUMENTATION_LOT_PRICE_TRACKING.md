# Lot-Based Price Tracking System — Documentation

## Purpose

Track **associated sale prices** for lot-tracked items sold by SER-VIS and send email alerts when:
1. A **new lot** is sold for the first time
2. The **associated price** of an existing lot increases in the Price List

The "associated price" is defined as **Price List Unit Price × 2**.

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                     SQL Server 192.168.10.31                    │
│                    Database: DrGiorgini_Logistica               │
│                                                                 │
│  ┌────────────────────┐      ┌──────────────────────────────┐   │
│  │  ItemMaxSalePrice   │      │  ItemMaxSalePriceHistory     │   │
│  │  (Current state)    │      │  (Audit trail)              │   │
│  └─────────┬───────────┘      └──────────────┬───────────────┘   │
│            │                                  │                    │
│            └─────────── usp_UpdateItemMaxSalePrice ──────────────┘
│                                │                                 │
│                                │ (linked server)                 │
│                                ▼                                 │
└─────────────────────────────────────────────────────────────────┘
                                │
                                ▼
  ┌──────────────────────────────────────────────────────────────┐
  │          SQL Server 192.168.20.100 (BC203-Prod)             │
  │                                                              │
  │  ┌──────────────────────┐    ┌───────────────────────────┐   │
  │  │ Item Ledger Entry    │    │ Price List Line           │   │
  │  │ (Sales records)      │◄──►│ (Lot-based pricing)       │   │
  │  └──────────────────────┘    └───────────────────────────┘   │
  └──────────────────────────────────────────────────────────────┘
```

---

## Database 1: DrGiorgini_Logistica (192.168.10.31)

### Local Tables

#### `dbo.ItemMaxSalePrice` — Current Max Sale Price per Lot

This table holds the **current tracked state** for each lot. It is the target of the MERGE operation in the stored procedure.

| Column | Type | Nullable | Description |
|--------|------|----------|-------------|
| `Item No_` | NVARCHAR(50) | NOT NULL | Item code (part of composite PK) |
| `Lot_No` | NVARCHAR(50) | NOT NULL | Lot/batch number (part of composite PK) |
| `Max Sale Price` | DECIMAL(18,4) | NOT NULL | Mirrors `Associated_Price` (kept for backward compat) |
| `Last Sale Date` | DATE | NOT NULL | Most recent sale date for this lot |
| `Last Updated` | DATETIME2 | NOT NULL | When this record was last modified (default: `SYSUTCDATETIME()`) |
| `Original_Unit_Price` | DECIMAL(18,4) | YES | Unit Price from Price List Line (without the ×2 multiplier) |
| `Associated_Price` | DECIMAL(18,4) | YES | Calculated price = `Original_Unit_Price × 2` |
| `Product_Description` | NVARCHAR(200) | YES | Description from Price List Line |

**PK:** `PRIMARY KEY CLUSTERED ([Item No_], [Lot_No])` — composite to allow multiple lots per item.

---

#### `dbo.ItemMaxSalePriceHistory` — Audit Trail

This table records every change (inserts + updates) as an immutable audit trail.

| Column | Type | Nullable | Description |
|--------|------|----------|-------------|
| `Id` | BIGINT | NOT NULL | Auto-increment identity |
| `Item No_` | NVARCHAR(50) | NOT NULL | Item code |
| `Lot_No` | NVARCHAR(50) | YES | Lot/batch number |
| `Old Price` | DECIMAL(18,4) | YES | Previous associated price (NULL for new lots) |
| `New Price` | DECIMAL(18,4) | NOT NULL | New associated price |
| `Original_Unit_Price` | DECIMAL(18,4) | YES | Unit Price from Price List Line |
| `Associated_Price` | DECIMAL(18,4) | YES | Calculated price = `Original_Unit_Price × 2` |
| `Product_Description` | NVARCHAR(200) | YES | Description from Price List Line |
| `Sale Date` | DATE | NOT NULL | Last sale date for the lot |
| `Is New Item` | BIT | NOT NULL | Renamed semantically to "Is New Lot": 1 = new lot, 0 = price increase |
| `Changed At` | DATETIME2 | NOT NULL | Timestamp of the change (default: `SYSUTCDATETIME()`) |

---

### Local Stored Procedure

#### `usp_UpdateItemMaxSalePrice`

**Purpose:** Detect new lots and price increases, persist changes, and send email alert.

**Parameter:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `@SendEmail` | BIT | 1 | Set to 0 to suppress the email notification |

**Execution:**
```sql
-- First run (no email to avoid flooding):
EXEC dbo.usp_UpdateItemMaxSalePrice @SendEmail = 0;

-- Subsequent runs (with email):
EXEC dbo.usp_UpdateItemMaxSalePrice;
-- or:
EXEC dbo.usp_UpdateItemMaxSalePrice @SendEmail = 1;
```

**Algorithm (5 steps):**

##### Step 1: Read Source Prices from BC
- Query `BC Item Ledger Entry` for sales (`Entry Type = 1`) from **Jan 1, 2026** onwards with non-empty `Lot No_`
- Join with `BC Price List Line` where `Source Type = 60000` (lot-based pricing), matching on `Source No_ = Lot No_` and `Asset No_ = Item No_`
- Only consider Price List Codes starting with `"L"` (codes starting with `"P"` are excluded)
- If multiple Price List Codes exist for the same lot, take the one with the **highest** (lexicographically largest) code value — this represents the most recent/valid price
- Group by `Item No_`, `Lot No_`, and `Unit Price` to get the latest sale date per lot
- Calculate `Associated_Price = Unit Price × 2`
- Store result in `#SourcePrices` temp table

##### Step 2: Identify Changes
- LEFT JOIN `#SourcePrices` with `ItemMaxSalePrice` on `(Item No_, Lot_No)`
- Select rows where:
  - `ItemMaxSalePrice` has no matching record → **new lot** (`Is_New_Lot = 1`)
  - OR source `Associated_Price` > stored `Associated_Price` → **price increased** (`Is_New_Lot = 0`)
- Store result in `#Changes` temp table

##### Step 3: Apply Changes via MERGE
- If `#Changes` is not empty, execute `MERGE INTO ItemMaxSalePrice`
- On match (existing lot): update `Original_Unit_Price`, `Associated_Price`, `Product_Description`, `Max Sale Price`, `Last Sale Date`, `Last Updated`
- On no match (new lot): insert all columns

##### Step 4: Write Audit Trail
- Insert all rows from `#Changes` into `ItemMaxSalePriceHistory`
- Captures old and new prices, sale date, and change timestamp

##### Step 5: Send Email (Conditional)
- Only if `@SendEmail = 1`: build an HTML table with all changes and send via `sp_send_dbmail`
- Email columns: Articolo, Lotto, Descrizione, Prezzo Originale (€), Prezzo Associato (€), Ultima Vendita, Tipo
- Email footer explains: "Prezzo Associato = Prezzo Originale × 2"
- Recipients: `domenico.camasta@gmail.com`; `massimiliano.zaccarini@drgiorgini.com`; `silvano.montevecchi@drgiorgini.com`; `roberta.gentilini@drgiorgini.com`
- Profile: `Invio mail`

---

### Local View

#### `dbo.SerVisOldestSaleTracking`

**Not used by** `usp_UpdateItemMaxSalePrice` but accesses the **same Business Central tables**.

**Purpose:** Track the oldest lot assigned to each line of a sales shipment, linking internal shipment numbers (SR No) to external delivery note numbers (MVS Bolla No).

| Column | Source | Description |
|--------|--------|-------------|
| `Internal_SR_No` | H_Base.No_ | Internal shipment number |
| `MVS_Bolla_No` | H_Ext.Nr_ Bolla Definitiva | External delivery note number |
| `Item_No` | L_Base.No_ | Item shipped |
| `Lot_Number` | Subquery on ILE | First lot no. assigned to the item on this document |
| `Unit Price` | L_Base.Unit Price | Sale price from shipment line |
| `Posting Date` | H_Base.Posting Date | Shipment date |
| `Sell-to Customer Name` | H_Base.Sell-to Customer Name | Customer name |

**Tables joined:**
- `SER-VIS$Sales Shipment Header$437dbf0e-...` (base header, alias H_Base)
- `SER-VIS$Sales Shipment Header$eb03b4b9-...` (extension header, alias H_Ext — contains "Nr. Bolla Definitiva")
- `SER-VIS$Sales Shipment Line$437dbf0e-...` (shipment lines, alias L_Base)
- Subquery on `SER-VIS$Item Ledger Entry$437dbf0e-...` for Lot No_

---

### Other Local Tables (Legacy)

#### `dbo.Logistica_Tb_Prezzi_Nuovi_Servis`
A simpler table tracking new prices for SER-VIS items (manually inserted). Structure:
- `Id` (INT)
- `CodiceArticolo` (NVARCHAR)
- `PrezzoEuro` (DECIMAL)
- `IsNuovo` (BIT)
- `DataInserimento` (DATETIME)
- `UtenteInserimento` (NVARCHAR)

**Not used by** `usp_UpdateItemMaxSalePrice`.

---

## Database 2: BC203-Prod (192.168.20.100) — Linked Server

### Business Central Tables (SER-VIS Company)

> **Note:** The GUID suffixes (`437dbf0e-84ff-417a-965d-ed2bb9650972`) identify which BC extension owns the table. Tables with suffix `eb03b4b9-5b68-4e34-8fdf-743c67fd707e` are custom extensions.

#### `SER-VIS$Item Ledger Entry$437dbf0e-...`

The **source of truth for sales data**. Accessed via linked server `192.168.20.100`.

| Column | Type | Used In | Description |
|--------|------|---------|-------------|
| `Item No_` | NVARCHAR(20) | SP | Item code |
| `Posting Date` | DATETIME | SP | Date of transaction |
| `Entry Type` | INT | SP WF | 1 = Sale, other values = other transaction types |
| `Document No_` | NVARCHAR(20) | View | Document number linking to shipment |
| `Source No_` | NVARCHAR(20) | — | Source document number |
| `Lot No_` | NVARCHAR(50) | SP View | Lot/batch number assigned to the item movement |
| `Quantity` | DECIMAL | — | Quantity moved |

**Filter condition in SP:**
- `Entry Type = 1` (sale)
- `Posting Date >= '2026-01-01'`
- `Lot No_ IS NOT NULL AND Lot No_ <> ''`

---

#### `SER-VIS$Price List Line$437dbf0e-...`

The **source of truth for lot-based pricing**. Accessed via linked server `192.168.20.100`.

| Column | Type | Used In | Description |
|--------|------|---------|-------------|
| `Price List Code` | NVARCHAR(20) | SP | Price list identifier. Codes starting with `L` are active; codes starting with `P` are ignored. |
| `Source Type` | INT | SP WF | 60000 = lot-based pricing |
| `Source No_` | NVARCHAR(20) | SP | Lot/batch number (matches ILE.Lot No_) |
| `Parent Source No_` | NVARCHAR(20) | — | Parent source reference |
| `Asset No_` | NVARCHAR(20) | SP | Item code (matches ILE.Item No_) |
| `Unit Price` | DECIMAL | SP | The base unit price for this lot |
| `Description` | NVARCHAR(100) | SP | Product description / lot description |
| `Starting Date` | DATETIME | — | Price validity start |
| `Ending Date` | DATETIME | — | Price validity end (1753-01-01 = no end) |
| `Minimum Quantity` | DECIMAL | — | Min. quantity for this price tier |
| `Unit of Measure Code` | NVARCHAR(10) | — | UOM (typically NR = pieces) |

**Join conditions in SP:**
```sql
pll.[Source Type] = 60000
AND pll.[Source No_] = ile.[Lot No_]
AND pll.[Asset No_] = ile.[Item No_]
AND pll.[Price List Code] LIKE 'L%'
AND pll.[Price List Code] = (
    SELECT MAX([Price List Code])
    FROM SER-VIS$Price List Line
    WHERE Source Type = 60000
      AND Source No_ = ile.[Lot No_]
      AND Asset No_ = ile.[Item No_]
      AND Price List Code LIKE 'L%'
)
```

---

#### `SER-VIS$Sales Shipment Header$437dbf0e-...` (Base)

Used by the view `SerVisOldestSaleTracking`. Contains the canonical BC shipment number.

| Column | Type | Description |
|--------|------|-------------|
| `No_` | NVARCHAR(20) | Shipment number (PK) |
| `Posting Date` | DATETIME | Shipment posting date |
| `Sell-to Customer Name` | NVARCHAR(100) | Customer name |

---

#### `SER-VIS$Sales Shipment Header$eb03b4b9-...` (Extension)

Used by the view `SerVisOldestSaleTracking`. Custom extension adding the "Nr. Bolla Definitiva" (external delivery note number).

| Column | Type | Description |
|--------|------|-------------|
| `No_` | NVARCHAR(20) | Shipment number (FK to base header) |
| `Nr_ Bolla Definitiva` | NVARCHAR(20) | External MVS delivery note number |

---

#### `SER-VIS$Sales Shipment Line$437dbf0e-...`

Used by the view `SerVisOldestSaleTracking`. Contains line-level shipment data including Unit Price.

| Column | Type | Description |
|--------|------|-------------|
| `Document No_` | NVARCHAR(20) | FK to shipment header |
| `Line No_` | INT | Line number |
| `No_` | NVARCHAR(20) | Item number |
| `Type` | INT | 2 = Item |
| `Unit Price` | DECIMAL | Sale price per unit |
| `Quantity` | DECIMAL | Quantity shipped |
| `Description` | NVARCHAR(100) | Item description |

---

## Data Flow Summary

```
                 ┌───────────────────────┐
                 │  BC Item Ledger Entry  │
                 │  (Sales from Jan 2026) │
                 └───────────┬───────────┘
                             │ Entry Type = 1 (Sale)
                             │ Lot No_ IS NOT NULL
                             ▼
           ┌─────────────────────────────┐
           │  BC Price List Line         │
           │  (Source Type = 60000)      │
           │  MAX(Price List Code) LIKE  │
           │  'L%'                       │
           └─────────────┬───────────────┘
                         │ INNER JOIN on Lot No_ + Item No_
                         ▼
                ┌──────────────────┐
                │  #SourcePrices   │  ◄── Associated_Price = Unit Price × 2
                │  (temp table)    │
                └────────┬─────────┘
                         │ LEFT JOIN with ItemMaxSalePrice
                         ▼
                ┌──────────────────┐
                │    #Changes      │  ◄── Only NEW lots or PRICE INCREASES
                │  (temp table)    │
                └────────┬─────────┘
                         │
          ┌──────────────┼──────────────┐
          │              │              │
          ▼              ▼              ▼
   ┌──────────┐  ┌──────────────┐  ┌───────┐
   │  MERGE   │  │  Audit to    │  │ Send  │
   │  INTO    │  │  History     │  │ Email │
   │ MaxPrice │  │  Table       │  │ (opt) │
   └──────────┘  └──────────────┘  └───────┘
```

---

## Alert Conditions

| Condition | Is_New_Lot | Triggered? |
|-----------|-----------|------------|
| Lot sold for the first time | 1 | ✅ "Nuovo lotto" |
| Lot's price increased in Price List Line | 0 | ✅ "Prezzo aumentato" |
| Lot's price decreased in Price List Line | 0 | ❌ No (only increases detected) |
| Lot's price unchanged, more sales made | — | ❌ No |
| New price entered in Price List Line for an unsold lot | — | ❌ No (no ILE record) |

---

## Important Notes

1. **Collation handling:** All string comparisons use `COLLATE DATABASE_DEFAULT` where mixing local and linked-server data to avoid collation conflicts.

2. **Linked server performance:** The queries against `192.168.20.100` are distributed queries. Large result sets (17k+ ILE records) may take time — consider using `SET ROWCOUNT` or incremental batches if needed.

3. **Price List Code selection:** The subquery `MAX([Price List Code])` selects the highest lexicographic value. Since codes follow the pattern `L0000000000000XXXXX`, the highest code = most recently created price list entry for that lot.

4. **First run behavior:** With empty target tables, ALL lots from the source query are treated as "new" and inserted. Suppress email (`@SendEmail = 0`) to avoid a massive notification.

5. **Backward compatibility:** The `Max Sale Price` column in `ItemMaxSalePrice` is kept and populated with the same value as `Associated_Price`. This field was originally the only price column before the refactor.

6. **Original `NAV5_ItemLedgerEntry`** (local table) is NOT used by the stored procedure. It is a legacy table with limited columns (no Document No_, no Posting Date). The SP queries the BC version directly via linked server.

---

## File Inventory

| File | Path | Description |
|------|------|-------------|
| `usp_UpdateItemMaxSalePrice.sql` | `C:\Sviluppo\automazione-prezzi\usp_UpdateItemMaxSalePrice.sql` | Stored procedure creation script |
| `servisOldestSaleTracking.sql` | `C:\Sviluppo\automazione-prezzi\servisOldestSaleTracking.sql` | View creation script (read-only, independent) |
| `connection.txt` | `C:\Sviluppo\automazione-prezzi\connection.txt` | Connection string for DrGiorgini_Logistica |
| This file | `C:\Sviluppo\automazione-prezzi\DOCUMENTATION_LOT_PRICE_TRACKING.md` | System documentation |
