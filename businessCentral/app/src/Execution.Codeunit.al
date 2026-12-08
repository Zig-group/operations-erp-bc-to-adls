// Copyright (c) Microsoft Corporation.
// Licensed under the MIT License. See LICENSE in the project root for license information.
namespace Zig.ADLSE;

using System.Environment;
using System.Reflection;
using System.Threading;

codeunit 11007167 "ADLSE Execution"
{
    trigger OnRun()
    var
        ADLSETable: Record "ADLSE Table";
    begin
        // Runs from the job queue or a background session: an export that is still running must not
        // make the job queue entry fail, as that stops its recurrence.
        StartScheduledExport(ADLSETable);
    end;

    var
        EmitTelemetry: Boolean;
        ExportStartingRunID: Integer;
        ExportRefreshedAt: DateTime;
        ExportStartedTxt: Label 'Data export started for %1 out of %2 tables. Please refresh this page to see the latest export state for the tables. Only those tables that either have had changes since the last export or failed to export last time have been included. The tables for which the exports could not be started have been queued up for later.', Comment = '%1 = number of tables to start the export for. %2 = total number of tables enabled for export.';
        SuccessfulStopMsg: Label 'The export process was stopped successfully.';
        ClearSchemaExportedOnMsg: Label 'The schema export date has been cleared.';
        ExportAlreadyRunningErr: Label 'An export is already running for this company. Please wait for it to finish before starting a new export.';
        CouldNotStartExportErr: Label 'The export could not be started for this table. It is exported again with the next export. Error: %1', Comment = '%1 = error text';
        CouldNotStartExportSessionErr: Label 'The export could not be started, as no background session could be started for it. Please try again later.';


    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Field", 'r')]
    internal procedure StartExport()
    var
        ADLSETable: Record "ADLSE Table";
    begin
        StartExport(ADLSETable);
    end;

    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Field", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Sync Companies", 'r')]
    internal procedure StartExport(var AdlseTable: Record "ADLSE Table")
    begin
        StartExport(AdlseTable, true);
    end;

    /// <summary>
    /// Starts the export like StartExport, but skips it without an error when an export is already running.
    /// </summary>
    internal procedure StartScheduledExport(var AdlseTable: Record "ADLSE Table")
    begin
        StartExport(AdlseTable, false);
    end;

    local procedure StartExport(var AdlseTable: Record "ADLSE Table"; ErrorIfRunning: Boolean)
    var
        ADLSERunExport: Codeunit "ADLSE Run Export";
        ReservationId: Guid;
        ExportSucceeded: Boolean;
        ErrorText: Text;
    begin
        if not ReserveExport(ErrorIfRunning, ReservationId) then
            exit;

        // Run the export in isolation, so that the reservation is also released when it fails.
        ExportSucceeded := ADLSERunExport.Run(AdlseTable);
        if not ExportSucceeded then begin
            ErrorText := GetLastErrorText();
            ReleaseSyncCompaniesSession();
        end;

        FinishExport(AdlseTable, ADLSERunExport, ExportSucceeded);

        if not ExportSucceeded then
            Error(ErrorText);
    end;

    /// <summary>
    /// Starts the export of all enabled tables in a background session, and returns as soon as that session has been
    /// started. Checking every table for changes can take minutes, which exceeds the time a web service client waits.
    /// The setup, the storage and a running export are still checked here, so that these errors reach the caller.
    /// Until the background session has registered a run for every table it starts, a run for table ID 0 is in
    /// process, so that a client that polls for runs in process waits for the whole export.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Setup", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'rimd')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Run", 'rimd')]
    internal procedure StartExportInBackground()
    var
        ADLSESetupRec: Record "ADLSE Setup";
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSESetup: Codeunit "ADLSE Setup";
        ADLSECommunication: Codeunit "ADLSE Communication";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
        CustomDimensions: Dictionary of [Text, Text];
        ReservationId: Guid;
        DispatcherSessionID: Integer;
        RunID: Integer;
    begin
        ADLSESetup.CheckSetup(ADLSESetupRec);
        if ADLSESetupRec.GetStorageType() = ADLSESetupRec."Storage Type"::"Azure Data Lake" then //Because Fabric doesn't have do create a container
            ADLSECommunication.SetupBlobStorage();

        if not ReserveExport(true, ReservationId) then
            exit;

        // Read by SystemId, as the export may have been stopped and reserved by another export since it was reserved.
        // The lock makes a stop wait until the reservation and the run are committed. Like a stop, lock the
        // reservation before the runs, so that both cannot wait for each other.
        ADLSECurrentSession.ReadIsolation := IsolationLevel::UpdLock;
        if not ADLSECurrentSession.GetBySystemId(ReservationId) then
            Error(ExportAlreadyRunningErr);
        RunID := ADLSERun.RegisterExportStarting();
        Commit(); // the background session takes over the reservation and the run

        if not Session.StartSession(DispatcherSessionID, Codeunit::"ADLSE Export Dispatcher", CompanyName(), ADLSECurrentSession, ADLSESessionManager.GetExportSessionTimeout()) then begin
            ADLSECurrentSession.ReleaseExport();
            ADLSERun.EndExportStarting(RunID);
            Commit();
            ADLSESessionManager.EnsurePendingQueueProcessing();
            Commit();
            CustomDimensions.Add('Error text', GetLastErrorText());
            Log('ADLSE-064', 'The export was not started, as the background session that starts the table exports could not be started.', Verbosity::Error, CustomDimensions);
            Error(CouldNotStartExportSessionErr);
        end;

        if ADLSESetupRec."Emit telemetry" then begin
            CustomDimensions.Add('Dispatcher session ID', Format(DispatcherSessionID));
            Log('ADLSE-062', 'The export was handed over to a background session that starts the table exports.', Verbosity::Normal, CustomDimensions);
        end;
    end;

    /// <summary>
    /// Starts the export of all enabled tables in the background session started by StartExportInBackground.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'rmd')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Run", 'rmd')]
    internal procedure RunDispatchedExport(HandedOverReservation: Record "ADLSE Current Session")
    var
        ADLSETable: Record "ADLSE Table";
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSERunExport: Codeunit "ADLSE Run Export";
        CustomDimensions: Dictionary of [Text, Text];
        RunID: Integer;
        ExportSucceeded: Boolean;
        ErrorText: Text;
    begin
        if not ADLSECurrentSession.TakeOverExportReservation(HandedOverReservation) then begin
            Commit();
            Log('ADLSE-063', 'The background session did not start the table exports, as the export reservation was no longer the one handed over to it. The export was probably stopped meanwhile.', Verbosity::Warning);
            exit;
        end;
        RunID := ADLSERun.FindExportStartingRun();
        Commit(); // makes the take-over visible to other sessions

        ADLSERunExport.SetExportStartingRunID(RunID);
        ExportSucceeded := ADLSERunExport.Run(ADLSETable);
        if not ExportSucceeded then begin
            ErrorText := GetLastErrorText();
            CustomDimensions.Add('Error text', ErrorText);
            CustomDimensions.Add('Error stack', GetLastErrorCallStack());
            ReleaseSyncCompaniesSession();
        end;
        // Like a stop, change the reservation before the runs, so that both cannot wait for each other.
        // Both changes are committed together by FinishExport.
        ADLSECurrentSession.ReleaseExport();
        if ExportSucceeded then
            // Every started or queued table has a run in process by now.
            ADLSERun.EndExportStarting(RunID)
        else begin
            ADLSERun.FailExportStarting(RunID, ErrorText);
            Log('ADLSE-065', 'The export failed while the table exports were being started in the background.', Verbosity::Error, CustomDimensions);
        end;

        FinishExport(ADLSETable, ADLSERunExport, ExportSucceeded);
    end;

    local procedure FinishExport(var AdlseTable: Record "ADLSE Table"; var ADLSERunExport: Codeunit "ADLSE Run Export"; ExportSucceeded: Boolean)
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
        ADLSEExecute: Codeunit "ADLSE Execute";
        ADLSEUtil: Codeunit "ADLSE Util";
    begin
        ADLSECurrentSession.ReleaseExport();
        Commit();

        // While the export was reserved, ending export sessions left the pending tables and the
        // export finished notification to this session.
        ADLSESessionManager.EnsurePendingQueueProcessing();
        if (ADLSERunExport.GetStartedCount() > 0) or (ADLSERunExport.GetFailedToStartCount() > 0) or not ExportSucceeded then
            ADLSEExecute.NotifyExportFinishedIfDone(AdlseTable, ADLSEUtil.GetTableCaption(AdlseTable."Table ID"));
    end;

    /// <summary>
    /// Sets the run of the starting export that RunExport keeps refreshing while it starts the table exports.
    /// </summary>
    internal procedure SetExportStartingRunID(RunID: Integer)
    begin
        ExportStartingRunID := RunID;
    end;

    /// <summary>
    /// Keeps the export reservation, and the run of a starting export, in use while the table exports are started.
    /// Other sessions cannot always see whether this session is still active, e.g. when it runs on another server instance.
    /// </summary>
    local procedure RefreshExportInProgress()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
    begin
        if ExportRefreshedAt <> 0DT then
            if CurrentDateTime() - ExportRefreshedAt < 60 * 1000 then
                exit;
        ADLSECurrentSession.RefreshExportReservation();
        if ExportStartingRunID <> 0 then
            ADLSERun.RefreshExportStarting(ExportStartingRunID);
        ExportRefreshedAt := CurrentDateTime();
    end;

    /// <summary>
    /// Exports the enabled tables. To be run only by the session that holds the export reservation.
    /// </summary>
    /// <returns>The number of tables for which an export session was started.</returns>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Field", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Sync Companies", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Run", 'rm')]
    internal procedure RunExport(var AdlseTable: Record "ADLSE Table"; var FailedToStart: Integer) Started: Integer
    var
        ADLSESetupRec: Record "ADLSE Setup";
        ADLSEField: Record "ADLSE Field";
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSESyncCompanies: Record "ADLSE Sync Companies";
        ADLSESetup: Codeunit "ADLSE Setup";
        ADLSECommunication: Codeunit "ADLSE Communication";
        ADLSEStartTableExport: Codeunit "ADLSE Start Table Export";
        ADLSEExternalEvents: Codeunit "ADLSE External Events";
        ADLSEUtil: Codeunit "ADLSE Util";
        CustomDimensions: Dictionary of [Text, Text];
        Counter: Integer;
        HasSyncCompanyRecord: Boolean;
        ExportStopped: Boolean;
    begin
        ADLSESetup.CheckSetup(ADLSESetupRec);
        EmitTelemetry := ADLSESetupRec."Emit telemetry";

        HasSyncCompanyRecord := ADLSESyncCompanies.Get(CompanyName());
        if HasSyncCompanyRecord then begin // Possible Multi Company export Create session So that is can be stopped.
            ADLSECurrentSession.Start(ADLSESyncCompanies.RecordId.TableNo);
            Commit(); // To make sure session is stored before starting exports
        end;

        if (ExportStartingRunID = 0) and (ADLSESetupRec.GetStorageType() = ADLSESetupRec."Storage Type"::"Azure Data Lake") then //Because Fabric doesn't have do create a container. A dispatched export checked the storage before.
            ADLSECommunication.SetupBlobStorage();

        ADLSEExternalEvents.OnExport(ADLSESetupRec);

        if EmitTelemetry then
            Log('ADLSE-022', 'Starting export for all tables', Verbosity::Normal);
        ADLSETable.SetRange(Enabled, true);
        if ADLSETable.FindSet(false) then
            repeat
                Counter += 1;
                ADLSEField.SetRange("Table ID", ADLSETable."Table ID");
                ADLSEField.SetRange(Enabled, true);
                if not ADLSEField.IsEmpty() then begin
                    // Start each table in isolation, so that an error for one table (e.g. a lock timeout
                    // while checking for changes) neither aborts nor skips the export of the other tables.
                    RefreshExportInProgress();
                    Commit();
                    // The export was stopped meanwhile, which removed the reservation of this session.
                    if not ADLSECurrentSession.IsExportReservedByCurrentSession() then begin
                        ExportStopped := true;
                        LogExportStoppedWhileStarting(Started, Counter);
                    end else begin
                        Clear(ADLSEStartTableExport);
                        ADLSEStartTableExport.SetEmitTelemetry(EmitTelemetry);
                        if ADLSEStartTableExport.Run(ADLSETable) then begin
                            if ADLSEStartTableExport.WasStarted() then
                                Started += 1;
                        end else begin
                            FailedToStart += 1;
                            RegisterTableStartFailed(ADLSETable."Table ID");
                        end;
                    end;
                end;
            until (ADLSETable.Next() = 0) or ExportStopped;

        // When the export was stopped, the session entry was already removed and may have been reused by a new export.
        if HasSyncCompanyRecord and not ExportStopped then begin
            Commit(); // End the read-only transaction before deleting
            ADLSECurrentSession.Stop(Database::"ADLSE Sync Companies", EmitTelemetry, ADLSEUtil.GetTableCaption(Database::"ADLSE Sync Companies"));
        end;

        Message(ExportStartedTxt, Started, Counter);
        if EmitTelemetry then begin
            CustomDimensions.Add('Started', Format(Started));
            CustomDimensions.Add('Tables', Format(Counter));
            CustomDimensions.Add('FailedToStart', Format(FailedToStart));
            Log('ADLSE-001', StrSubstNo(ExportStartedTxt, Started, Counter), Verbosity::Normal, CustomDimensions);
        end;

        OnAfterStartExport(AdlseTable);
    end;

    /// <summary>
    /// Reserves the export of the company for the current session. Refuses to start an export while
    /// another session holds the reservation, or while a table of an earlier export is still in process.
    /// An export is never cancelled because its session is not listed as active, as the active sessions
    /// do not reliably list all running export sessions. Only runs that exceeded the session timeout are failed.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'rid')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Run", 'rm')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Pending Table", 'rd')]
    local procedure ReserveExport(ErrorIfRunning: Boolean; var ReservationId: Guid): Boolean
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
        CustomDimensions: Dictionary of [Text, Text];
        Reserved: Boolean;
        Reason: Text;
    begin
        Reserved := ADLSECurrentSession.TryReserveExport(ReservationId);
        // A session never holds the reservation when it starts an export. A reservation that appears to be its own is
        // held by a session with the same session ID on another server instance, so it must neither be used nor released.
        if Reserved and IsNullGuid(ReservationId) then begin
            Reserved := false;
            Reason := 'The export is reserved by a session with the same session ID, probably on another server instance.';
        end;
        // Checked after the reservation, so that no other export can start in between.
        if not Reserved then begin
            if Reason = '' then
                Reason := 'The export is reserved by another session.';
        end else begin
            ADLSERun.CancelExpiredRuns();
            // Holding the reservation, no background session is starting an export.
            ADLSERun.CancelOrphanedExportStartingRuns();
            if ADLSECurrentSession.AreAnySessionsActive() then
                Reason := 'Export sessions of an earlier export are still active.'
            else
                if ADLSERun.AnyRunInProcess() then
                    Reason := 'Tables of an earlier export are still in process.';
        end;
        if Reason = '' then begin
            Commit(); // makes the reservation visible to other sessions
            exit(true);
        end;

        if Reserved then
            ADLSECurrentSession.ReleaseExport();
        // Queued tables keep the export refused, so make sure a task still starts them.
        ADLSESessionManager.EnsurePendingQueueProcessing();
        Commit();
        CustomDimensions.Add('Reason', Reason);
        if ErrorIfRunning then
            CustomDimensions.Add('Caller', 'Interactive or API')
        else
            CustomDimensions.Add('Caller', 'Scheduled');
        CustomDimensions.Add('Active export sessions', GetActiveExportSessions());
        Log('ADLSE-051', 'Export not started as an export is already running.', Verbosity::Warning, CustomDimensions);
        if ErrorIfRunning then
            Error(ExportAlreadyRunningErr);
        exit(false);
    end;

    /// <summary>
    /// Lists the active sessions, other than the current one, that export or hold the export reservation for the current company.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'r')]
    local procedure GetActiveExportSessions() Sessions: Text
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        Listed: Integer;
        NotListed: Integer;
    begin
        ADLSECurrentSession.SetRange("Company Name", CopyStr(CompanyName(), 1, MaxStrLen(ADLSECurrentSession."Company Name")));
        if ADLSECurrentSession.FindSet(false) then
            repeat
                if not ADLSECurrentSession.IsOwnedByCurrentSession() then
                    if ADLSECurrentSession.IsSessionActive() then
                        if Listed < 20 then begin
                            if Sessions <> '' then
                                Sessions += ', ';
                            Sessions += StrSubstNo('table %1: session %2', ADLSECurrentSession."Table ID", ADLSECurrentSession."Session ID");
                            Listed += 1;
                        end else
                            NotListed += 1;
            until ADLSECurrentSession.Next() = 0;
        if NotListed > 0 then
            Sessions += StrSubstNo(' and %1 more', NotListed);
    end;

    /// <summary>
    /// Removes the session entry for the multi company export that a failed export left for the current session.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'rd')]
    local procedure ReleaseSyncCompaniesSession()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        if ADLSECurrentSession.Get(Database::"ADLSE Sync Companies", CompanyName()) then
            if ADLSECurrentSession.IsOwnedByCurrentSession() then
                ADLSECurrentSession.Delete(false);
    end;

    local procedure RegisterTableStartFailed(TableID: Integer)
    var
        ADLSERun: Record "ADLSE Run";
        ADLSEUtil: Codeunit "ADLSE Util";
        CustomDimensions: Dictionary of [Text, Text];
        ErrorText: Text;
    begin
        ErrorText := GetLastErrorText();
        CustomDimensions.Add('Entity', ADLSEUtil.GetTableCaption(TableID));
        CustomDimensions.Add('Error text', ErrorText);
        CustomDimensions.Add('Error stack', GetLastErrorCallStack());
        ClearLastError();

        // A failed run makes sure the table is exported the next time, and is visible to the caller.
        ADLSERun.RegisterFailed(TableID, StrSubstNo(CouldNotStartExportErr, ErrorText), true);
        Commit();
        Log('ADLSE-055', 'Could not start the export for a table.', Verbosity::Error, CustomDimensions);
    end;

    local procedure LogExportStoppedWhileStarting(Started: Integer; Counter: Integer)
    var
        CustomDimensions: Dictionary of [Text, Text];
    begin
        CustomDimensions.Add('Started', Format(Started));
        CustomDimensions.Add('Tables processed', Format(Counter - 1));
        Log('ADLSE-060', 'The export was stopped while the tables were being started. No further tables are started.', Verbosity::Warning, CustomDimensions);
    end;

    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Setup", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Current Session", 'rd')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Run", 'm')]
    internal procedure StopExport()
    var
        ADLSESetup: Record "ADLSE Setup";
        ADLSERun: Record "ADLSE Run";
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        ADLSESetup.GetSingleton();
        if ADLSESetup."Emit telemetry" then
            Log('ADLSE-003', 'Stopping export sessions', Verbosity::Normal);

        ADLSESessionManager.ClearPendingTablesAllCompanies();
        ADLSECurrentSession.CancelAll();

        ADLSERun.CancelAllRuns();

        Message(SuccessfulStopMsg);
        if ADLSESetup."Emit telemetry" then
            Log('ADLSE-019', 'Stopped export sessions', Verbosity::Normal);
    end;

    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table", 'r')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Setup", 'm')]
    internal procedure SchemaExport()
    var
        ADLSESetup: Record "ADLSE Setup";
        ADLSETable: Record "ADLSE Table";
        ADLSECurrentSession: Record "ADLSE Current Session";
        AllObjWithCaption: Record AllObjWithCaption;
        ADLSEExecute: Codeunit "ADLSE Execute";
        ADLSEExternalEvents: Codeunit "ADLSE External Events";
        ProgressWindowDialog: Dialog;
        Progress1Msg: Label 'Current Table:           #1##########\', Comment = '#1: table caption';
    begin
        // ensure that no current export sessions running
        ADLSECurrentSession.CheckForNoActiveSessions();

        ADLSETable.Reset();
        ADLSETable.SetRange(Enabled, true);
        if not ADLSETable.FindSet(false) then
            exit;

        if GuiAllowed() then
            ProgressWindowDialog.Open(Progress1Msg);

        repeat
            if GuiAllowed() then begin
                AllObjWithCaption.SetRange("Object Type", AllObjWithCaption."Object Type"::Table);
                AllObjWithCaption.SetRange("Object ID", ADLSETable."Table ID");
                if AllObjWithCaption.FindFirst() then
                    if GuiAllowed() then
                        ProgressWindowDialog.Update(1, AllObjWithCaption."Object Caption");
            end;

            ADLSEExecute.ExportSchema(ADLSETable."Table ID");
        until ADLSETable.Next() = 0;

        if GuiAllowed() then
            ProgressWindowDialog.Close();

        ADLSESetup.GetSingleton();
        ADLSESetup."Schema Exported On" := CurrentDateTime();
        ADLSESetup.Modify(true);

        ADLSEExternalEvents.OnExportSchema(ADLSESetup);
    end;

    internal procedure ClearSchemaExportedOn(ErrInfo: ErrorInfo)
    begin
        ClearSchemaExportedOn();
    end;

    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Setup", 'm')]
    internal procedure ClearSchemaExportedOn()
    var
        ADLSESetup: Record "ADLSE Setup";
        ADLSEExternalEvents: Codeunit "ADLSE External Events";
    begin
        ADLSESetup.GetSingleton();
        ADLSESetup."Schema Exported On" := 0DT;
        ADLSESetup.Modify(true);
        if GuiAllowed() then
            Message(ClearSchemaExportedOnMsg);

        ADLSEExternalEvents.OnClearSchemaExportedOn(ADLSESetup);
    end;

    internal procedure ScheduleExport()
    var
        JobQueueEntry: Record "Job Queue Entry";
        ADLSEScheduleTaskAssignment: Report "ADLSE Schedule Task Assignment";
        SavedData: Text;
        xmldata: Text;
        Handled: Boolean;
    begin
        OnBeforeScheduleExport(Handled);
        if Handled then
            exit;

        JobQueueEntry.SetFilter("User ID", UserId());
        JobQueueEntry.SetRange("Object Type to Run", JobQueueEntry."Object Type to Run"::Report);
        JobQueueEntry.SetRange("Object ID to Run", Report::"ADLSE Schedule Task Assignment");
        JobQueueEntry.SetCurrentKey(SystemCreatedAt);
        JobQueueEntry.SetAscending(SystemCreatedAt, false);

        if JobQueueEntry.FindFirst() then
            SavedData := JobQueueEntry.GetReportParameters();

        xmldata := ADLSEScheduleTaskAssignment.RunRequestPage(SavedData);

        if xmldata <> '' then begin
            ADLSEScheduleTaskAssignment.CreateJobQueueEntry(JobQueueEntry);
            JobQueueEntry.SetReportParameters(xmldata);
            JobQueueEntry.Modify();
        end;
    end;

    internal procedure ScheduleMultiExport()
    var
        JobQueueEntry: Record "Job Queue Entry";
        ADLSEScheduleMultiTaskAssign: Report ADLSEScheduleMultiTaskAssign;
        SavedData: Text;
        xmldata: Text;
        Handled: Boolean;
    begin
        OnBeforeScheduleExport(Handled);
        if Handled then
            exit;

        JobQueueEntry.SetFilter("User ID", UserId());
        JobQueueEntry.SetRange("Object Type to Run", JobQueueEntry."Object Type to Run"::Report);
        JobQueueEntry.SetRange("Object ID to Run", Report::ADLSEScheduleMultiTaskAssign);
        JobQueueEntry.SetCurrentKey(SystemCreatedAt);
        JobQueueEntry.SetAscending(SystemCreatedAt, false);

        if JobQueueEntry.FindFirst() then
            SavedData := JobQueueEntry.GetReportParameters();

        xmldata := ADLSEScheduleMultiTaskAssign.RunRequestPage(SavedData);

        if xmldata <> '' then begin
            ADLSEScheduleMultiTaskAssign.CreateJobQueueEntry(JobQueueEntry);
            JobQueueEntry.SetReportParameters(xmldata);
            JobQueueEntry.Modify();
        end;
    end;

    internal procedure Log(EventId: Text; Message: Text; Verbosity: Verbosity)
    var
        CustomDimensions: Dictionary of [Text, Text];
    begin
        Log(EventId, Message, Verbosity, CustomDimensions);
    end;

    internal procedure Log(EventId: Text; Message: Text; Verbosity: Verbosity; CustomDimensions: Dictionary of [Text, Text])
    begin
        Session.LogMessage(EventId, Message, Verbosity, DataClassification::SystemMetadata, TelemetryScope::All, CustomDimensions);
    end;

    [InherentPermissions(PermissionObjectType::Table, Database::"ADLSE Table Last Timestamp", 'X')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table Last Timestamp", 'R')]
    [EventSubscriber(ObjectType::Codeunit, Codeunit::GlobalTriggerManagement, OnAfterGetDatabaseTableTriggerSetup, '', false, false)]
    local procedure GetDatabaseTableTriggerSetup(TableId: Integer; var OnDatabaseInsert: Boolean; var OnDatabaseModify: Boolean; var OnDatabaseDelete: Boolean; var OnDatabaseRename: Boolean)
    var
        ADLSETableLastTimestamp: Record "ADLSE Table Last Timestamp";
    begin
        if CompanyName() = '' then
            exit;

        // track deletes only if at least one export has been made for that table
        if ADLSETableLastTimestamp.ExistsUpdatedLastTimestamp(TableId) then
            OnDatabaseDelete := true;
    end;

    [InherentPermissions(PermissionObjectType::Table, Database::"ADLSE Table Last Timestamp", 'X')]
    [InherentPermissions(PermissionObjectType::Table, Database::"ADLSE Deleted Record", 'X')]
    [InherentPermissions(PermissionObjectType::Table, Database::"Deleted Tables Not to Sync", 'X')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Table Last Timestamp", 'R')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"ADLSE Deleted Record", 'RI')]
    [InherentPermissions(PermissionObjectType::TableData, Database::"Deleted Tables Not to Sync", 'r')]
    [EventSubscriber(ObjectType::Codeunit, Codeunit::GlobalTriggerManagement, OnAfterOnDatabaseDelete, '', false, false)]
    local procedure OnAfterOnDatabaseDelete(RecRef: RecordRef)
    var
        ADLSETableLastTimestamp: Record "ADLSE Table Last Timestamp";
        ADLSEDeletedRecord: Record "ADLSE Deleted Record";
        DeletedTablesNottoSync: Record "Deleted Tables Not to Sync";
    begin
        if RecRef.Number() = Database::"ADLSE Deleted Record" then
            exit;

        if RecRef.CurrentCompany() <> CompanyName() then //workarround for records which are deleted usings changecompany
            ADLSETableLastTimestamp.ChangeCompany(RecRef.CurrentCompany());

        if DeletedTablesNottoSync.Get(RecRef.Number()) then
            exit;

        // check if table is to be tracked.
        if not ADLSETableLastTimestamp.ExistsUpdatedLastTimestamp(RecRef.Number()) then
            exit;

        ADLSEDeletedRecord.TrackDeletedRecord(RecRef);
    end;

    [IntegrationEvent(false, false)]
    local procedure OnBeforeScheduleExport(var Handled: Boolean)
    begin

    end;

    [IntegrationEvent(false, false)]
    local procedure OnAfterStartExport(var ADLSETable: Record "ADLSE Table")
    begin
    end;
}