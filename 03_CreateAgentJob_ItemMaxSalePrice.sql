-- =====================================================================
-- 03_CreateAgentJob_ItemMaxSalePrice.sql
-- Database : msdb  (run this as sysadmin / SQLAgentOperatorRole)
-- Purpose  : Creates a SQL Server Agent Job that executes
--            [DrGiorgini_Logistica].[dbo].[usp_UpdateItemMaxSalePrice]
--            twice a day: 08:00 and 20:00 (local server time).
--
-- Prerequisites:
--   1. Table and procedure from scripts 01 and 02 must already exist.
--   2. Database Mail must be configured and a valid profile must exist.
--      To check:  SELECT * FROM msdb.dbo.sysmail_profile;
--   3. SQL Server Agent must be running.
-- =====================================================================

USE [msdb];
GO

-- ============================
-- Configuration – adjust here
-- ============================
DECLARE @JobName        NVARCHAR(128) = N'Update Item Max Sale Prices';
DECLARE @Category       NVARCHAR(128) = N'Automazione Prezzi';
-- Mail profile / recipients are now hardcoded inside the stored procedure.
-- Edit [dbo].[usp_UpdateItemMaxSalePrice] directly to change them.

-- ----------------------------------------------------------------
-- 0. Ensure job category exists
-- ----------------------------------------------------------------
IF NOT EXISTS (
    SELECT 1 FROM msdb.dbo.syscategories
    WHERE name = @Category AND category_class = 1)
BEGIN
    EXEC msdb.dbo.sp_add_category
        @class = N'JOB',
        @type  = N'LOCAL',
        @name  = @Category;
END

-- ----------------------------------------------------------------
-- 1. Drop old job (idempotent re-run)
-- ----------------------------------------------------------------
IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobName)
BEGIN
    EXEC msdb.dbo.sp_delete_job
        @job_name             = @JobName,
        @delete_unused_schedule = 1;
    PRINT 'Previous job deleted.';
END

-- ----------------------------------------------------------------
-- 2. Create the job
-- ----------------------------------------------------------------
EXEC msdb.dbo.sp_add_job
    @job_name    = @JobName,
    @enabled     = 1,
    @category_name = @Category,
    @description =
        N'Updates [DrGiorgini_Logistica].[dbo].[ItemMaxSalePrice] with the '
        + N'maximum unit sale price per item (Reason Code = VENDITA). '
        + N'Runs at 08:00 and 20:00 daily. Sends an e-mail alert on changes.';

-- ----------------------------------------------------------------
-- 3. Add the T-SQL job step
-- ----------------------------------------------------------------
EXEC msdb.dbo.sp_add_jobstep
    @job_name          = @JobName,
    @step_name         = N'Execute usp_UpdateItemMaxSalePrice',
    @subsystem         = N'TSQL',
    @command           = N'EXEC [dbo].[usp_UpdateItemMaxSalePrice];',
    @database_name     = N'DrGiorgini_Logistica',
    @on_success_action = 1,   -- 1 = Quit with success
    @on_fail_action    = 2;   -- 2 = Quit with failure

-- ----------------------------------------------------------------
-- 4. Schedule 1 – every day at 08:00
-- ----------------------------------------------------------------
IF EXISTS (SELECT 1 FROM msdb.dbo.sysschedules WHERE name = N'ItemMaxSalePrice_Morning')
    EXEC msdb.dbo.sp_delete_schedule @schedule_name = N'ItemMaxSalePrice_Morning', @force_delete = 1;

EXEC msdb.dbo.sp_add_schedule
    @schedule_name      = N'ItemMaxSalePrice_Morning',
    @freq_type          = 4,       -- Daily
    @freq_interval      = 1,       -- Every 1 day
    @freq_subday_type   = 1,       -- At the specified time
    @freq_subday_interval = 0,
    @active_start_time  = 080000;  -- 08:00:00

EXEC msdb.dbo.sp_attach_schedule
    @job_name      = @JobName,
    @schedule_name = N'ItemMaxSalePrice_Morning';

-- ----------------------------------------------------------------
-- 5. Schedule 2 – every day at 20:00
-- ----------------------------------------------------------------
IF EXISTS (SELECT 1 FROM msdb.dbo.sysschedules WHERE name = N'ItemMaxSalePrice_Evening')
    EXEC msdb.dbo.sp_delete_schedule @schedule_name = N'ItemMaxSalePrice_Evening', @force_delete = 1;

EXEC msdb.dbo.sp_add_schedule
    @schedule_name      = N'ItemMaxSalePrice_Evening',
    @freq_type          = 4,
    @freq_interval      = 1,
    @freq_subday_type   = 1,
    @freq_subday_interval = 0,
    @active_start_time  = 200000;  -- 20:00:00

EXEC msdb.dbo.sp_attach_schedule
    @job_name      = @JobName,
    @schedule_name = N'ItemMaxSalePrice_Evening';

-- ----------------------------------------------------------------
-- 6. Register job on the local server
-- ----------------------------------------------------------------
EXEC msdb.dbo.sp_add_jobserver
    @job_name    = @JobName,
    @server_name = N'(local)';

PRINT 'Job ''' + @JobName + ''' created and scheduled at 08:00 and 20:00 daily.';
GO
