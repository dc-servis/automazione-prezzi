-- =====================================================================
-- 00_CheckAndConfigureDatabaseMail.sql
-- Run this ONCE on 192.168.10.31 as sysadmin BEFORE creating the job.
-- It verifies Database Mail is enabled and shows existing profiles.
-- =====================================================================

USE [master];
GO

-- 1. Check if Database Mail XPs are enabled
SELECT
    name,
    value_in_use AS [Enabled]
FROM sys.configurations
WHERE name = 'Database Mail XPs';
-- If Enabled = 0, run the block below:

/*
EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;
EXEC sp_configure 'Database Mail XPs', 1;
RECONFIGURE;
EXEC sp_configure 'show advanced options', 0;
RECONFIGURE;
PRINT 'Database Mail XPs enabled.';
*/

GO

-- 2. List existing mail profiles (choose the right name for @MailProfile)
SELECT profile_id, name, description FROM msdb.dbo.sysmail_profile;

-- 3. List configured SMTP accounts
SELECT account_id, name, email_address, mailserver_name, port
FROM msdb.dbo.sysmail_account;

-- 4. Quick send test (adjust profile and recipient, then uncomment)
/*
EXEC msdb.dbo.sp_send_dbmail
    @profile_name = N'Default',          -- your profile name
    @recipients   = N'your@email.com',
    @subject      = N'Test Database Mail',
    @body         = N'Se ricevi questa email, Database Mail funziona correttamente.',
    @body_format  = N'TEXT';
PRINT 'Test email inviata.';
*/
GO

-- 5. If no profile exists, create one (adjust all values)
/*
-- Create SMTP account
EXEC msdb.dbo.sp_add_account
    @account_name            = N'SMTP Account',
    @email_address           = N'noreply@tuazienda.it',
    @display_name            = N'SQL Server Alerts',
    @mailserver_name         = N'smtp.tuazienda.it',   -- your SMTP server
    @port                    = 587,
    @enable_ssl              = 1,
    @username                = N'noreply@tuazienda.it',
    @password                = N'your_smtp_password';

-- Create profile
EXEC msdb.dbo.sp_add_profile @profile_name = N'Default';

-- Link account to profile
EXEC msdb.dbo.sp_add_profileaccount
    @profile_name    = N'Default',
    @account_name    = N'SMTP Account',
    @sequence_number = 1;

-- Grant access to all users
EXEC msdb.dbo.sp_grant_profile_access
    @profile_name   = N'Default',
    @grant_access   = 1,
    @username       = N'public';
PRINT 'Profile created.';
*/
GO
