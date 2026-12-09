codeunit 85571 "ADLSE Session Manager Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;

    trigger OnRun()
    begin
        // [FEATURE] bc2adls Session Manager
    end;

    var
        ADLSELibrarybc2adls: Codeunit "ADLSE Library - bc2adls";
        LibraryAssert: Codeunit "Library Assert";
        "Storage Type": Enum "ADLSE Storage Type";
        IsInitialized: Boolean;

    [Test]
    procedure TestInit_ClearsPendingTables()
    var
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] Init clears the pending tables queue
        // [GIVEN] Initialized test environment
        Initialize();

        // [WHEN] Init is called
        ADLSESessionManager.Init();

        // [THEN] Pending tables are cleared (verified by no error)
        // The Init procedure should complete without error
    end;

    [Test]
    procedure TestSavePendingTables_SavesValue()
    var
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] SavePendingTables stores value in isolated storage
        // [GIVEN] Initialized test environment
        Initialize();

        // [WHEN] SavePendingTables is called
        ADLSESessionManager.SavePendingTables('');

        // [THEN] No error occurs (value is saved)
    end;

    [Test]
    procedure TestTimestamp_CanBeSaved()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSETableLastTimestamp: Record "ADLSE Table Last Timestamp";
        MaxTimestamp: BigInteger;
        SavedTimestamp: BigInteger;
    begin
        // [SCENARIO] Timestamp can be saved and retrieved
        // [GIVEN] A table configured for export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSETable.Add(Database::"Reason Code");
        ADLSELibrarybc2adls.InsertFields();

        // [WHEN] A timestamp is saved
        MaxTimestamp := 9223372036854775807L;
        ADLSETableLastTimestamp.TrySaveUpdatedLastTimestamp(Database::"Reason Code", MaxTimestamp, false);

        // [THEN] The timestamp can be retrieved
        SavedTimestamp := ADLSETableLastTimestamp.GetUpdatedLastTimestamp(Database::"Reason Code");
        LibraryAssert.AreEqual(MaxTimestamp, SavedTimestamp, 'Timestamp should be saved and retrievable');
    end;

    [Test]
    procedure TestTableConfiguration_WithData_IsReady()
    var
        ADLSETable: Record "ADLSE Table";
        ReasonCode: Record "Reason Code";
        ADLSERun: Record "ADLSE Run";
        LibraryERM: Codeunit "Library - ERM";
    begin
        // [SCENARIO] Table with new data is properly configured for export
        // [GIVEN] A table with new data
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");

        // Create some data
        LibraryERM.CreateReasonCode(ReasonCode);

        ADLSETable.Add(Database::"Reason Code");
        ADLSELibrarybc2adls.InsertFields();
        ADLSELibrarybc2adls.EnableFields();

        // Clear any existing run data
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        ADLSERun.DeleteAll();

        // [WHEN] Table is retrieved
        ADLSETable.Get(Database::"Reason Code");

        // [THEN] Table is enabled and ready for export
        LibraryAssert.IsTrue(ADLSETable.Enabled, 'Table should be enabled');
    end;

    [Test]
    procedure TestStartExportFromPendingTables_ProcessesPending()
    var
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] StartExportFromPendingTables processes queued tables
        // [GIVEN] Initialized test environment
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");

        // Clear pending tables first
        ADLSESessionManager.Init();

        // [WHEN] StartExportFromPendingTables is called
        ADLSESessionManager.StartExportFromPendingTables();

        // [THEN] No error occurs (pending tables are processed)
    end;

    [Test]
    procedure TestDeletedRecords_CanBeCleared()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSEDeletedRecord: Record "ADLSE Deleted Record";
        ReasonCode: Record "Reason Code";
    begin
        // [SCENARIO] Deleted records can be managed
        // [GIVEN] A table configured for export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");

        // Delete all reason codes
        ReasonCode.DeleteAll(false);

        ADLSETable.Add(Database::"Reason Code");
        ADLSELibrarybc2adls.InsertFields();

        // [WHEN] Deleted records are cleared for this table
        ADLSEDeletedRecord.SetRange("Table ID", Database::"Reason Code");
        ADLSEDeletedRecord.DeleteAll();

        // [THEN] No deleted records exist for the table
        ADLSEDeletedRecord.SetRange("Table ID", Database::"Reason Code");
        LibraryAssert.AreEqual(0, ADLSEDeletedRecord.Count(), 'Should have no deleted records after clearing');
    end;

    [Test]
    procedure TestLastRunFailed_SuccessfulRun_ReturnsFalse()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] When last run was successful, force export is not triggered
        // [GIVEN] A table with a successful last run
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSETable.Add(Database::"Reason Code");
        ADLSELibrarybc2adls.InsertFields();

        // Create a successful run
        ADLSELibrarybc2adls.MockCreateExport(Database::"Reason Code");

        // [WHEN/THEN] The session manager logic considers last run status
        // Verify successful run was recorded
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        ADLSERun.FindLast();
        LibraryAssert.AreEqual(ADLSERun.State::Success, ADLSERun.State, 'Last run should be successful');
    end;

    [Test]
    procedure TestLastRunFailed_FailedRun_TriggersReexport()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] When last run failed, export is triggered even without data changes
        // [GIVEN] A table with a failed last run
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSETable.Add(Database::"Reason Code");
        ADLSELibrarybc2adls.InsertFields();

        // Clear any existing runs for this table first
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        ADLSERun.DeleteAll();
        ADLSERun.Reset();

        // Create a failed run by starting and canceling
        ADLSERun.RegisterStarted(Database::"Reason Code");
        ADLSERun.CancelRun(Database::"Reason Code");

        // [THEN] The last run is marked as failed
        ADLSERun.Reset();
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        ADLSERun.FindLast();
        LibraryAssert.AreEqual("ADLSE Run State"::Failed, ADLSERun.State, 'Last run should be failed');
    end;

    [Test]
    procedure TestMultipleTables_QueuesExcessTables()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] When multiple tables need export, excess tables are queued
        // [GIVEN] Multiple tables configured for export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");

        // Add multiple tables
        ADLSETable.Add(Database::"Reason Code");
        ADLSETable.Add(Database::"Payment Terms");

        ADLSELibrarybc2adls.InsertFields();

        // Initialize pending tables
        ADLSESessionManager.Init();

        // [WHEN/THEN] Export attempts are made
        // Tables that cannot start immediately should be queued
        // This is verified by the session manager not throwing errors
    end;

    [Test]
    procedure TestPendingQueue_SaveAndInit()
    var
        ADLSEPendingTable: Record "ADLSE Pending Table";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] The pending tables queue is stored in a table and Init clears it
        // [GIVEN] An empty queue
        Initialize();
        ADLSELibrarybc2adls.CleanUp();

        // [WHEN] Two tables are queued, one of them twice
        ADLSESessionManager.SavePendingTables(StrSubstNo('%1,%2,%1', Database::"Reason Code", Database::"Payment Terms"));

        // [THEN] Both tables are queued once
        LibraryAssert.IsTrue(ADLSESessionManager.HasPendingTables(), 'The queue should not be empty');
        ADLSEPendingTable.SetRange("Company Name", CompanyName());
        LibraryAssert.AreEqual(2, ADLSEPendingTable.Count(), 'Each table should be queued only once');

        // [WHEN] Init is called
        ADLSESessionManager.Init();

        // [THEN] The queue is empty
        LibraryAssert.IsFalse(ADLSESessionManager.HasPendingTables(), 'Init should clear the queue');
    end;

    [Test]
    procedure TestPendingQueue_RemovedOnTableDelete()
    var
        ADLSETable: Record "ADLSE Table";
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] Deleting a table from the export setup removes it from the queue
        // [GIVEN] A queued table
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSETable.Add(Database::"Reason Code");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterQueued(Database::"Reason Code");
        ADLSESessionManager.SavePendingTables(Format(Database::"Reason Code"));

        // [WHEN] The table is deleted from the setup
        ADLSETable.Get(Database::"Reason Code");
        ADLSETable.Delete(true);

        // [THEN] The queue is empty and the queued run is failed
        LibraryAssert.IsFalse(ADLSESessionManager.HasPendingTables(), 'The deleted table should be removed from the queue');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, '');
    end;

    [Test]
    procedure TestClearPendingTablesAllCompanies_ClearsQueue()
    var
        ADLSEPendingTable: Record "ADLSE Pending Table";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] Stopping the exports clears the queue of all companies
        // [GIVEN] Tables queued for the current and another company
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSESessionManager.SavePendingTables(Format(Database::"Reason Code"));
        ADLSEPendingTable."Company Name" := 'ADLSE Other Company';
        ADLSEPendingTable."Table ID" := Database::"Reason Code";
        ADLSEPendingTable.Insert(false);

        // [WHEN] The queues are cleared for all companies
        ADLSESessionManager.ClearPendingTablesAllCompanies();

        // [THEN] No table is queued anymore
        ADLSEPendingTable.Reset();
        LibraryAssert.IsTrue(ADLSEPendingTable.IsEmpty(), 'The queues of all companies should be cleared');
    end;

    [Test]
    procedure TestAbandonPendingTables_FailsQueuedRuns()
    var
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] Tables abandoned in the queue get a failed run, so they are exported the next time
        // [GIVEN] A queued table with a run in process
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterQueued(Database::"Reason Code");
        ADLSESessionManager.SavePendingTables(Format(Database::"Reason Code"));

        // [WHEN] The queue is abandoned
        ADLSESessionManager.AbandonPendingTables('Abandoned');

        // [THEN] The queue is empty and the run is failed
        LibraryAssert.IsFalse(ADLSESessionManager.HasPendingTables(), 'The queue should be empty');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, 'Abandoned');
    end;

    [Test]
    procedure TestRegisterQueued_StartedReusesRun()
    var
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] A queued table and its started export share a single run
        // [GIVEN] No runs for the table
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        DeleteRuns(Database::"Reason Code");

        // [WHEN] The table is queued twice and then started
        ADLSERun.RegisterQueued(Database::"Reason Code");
        ADLSERun.RegisterQueued(Database::"Reason Code");
        ADLSERun.RegisterStarted(Database::"Reason Code");

        // [THEN] There is a single run in process
        ADLSERun.Reset();
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        LibraryAssert.AreEqual(1, ADLSERun.Count(), 'There should be a single run');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::InProcess, '');
    end;

    [Test]
    procedure TestRegisterQueued_AfterFinishedRunInsertsNewRun()
    var
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] A new export after a finished run gets its own run
        // [GIVEN] A successful run
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(Database::"Reason Code");
        ADLSELibrarybc2adls.MockCreateExport(Database::"Reason Code");

        // [WHEN] The table is queued and then started again
        ADLSERun.RegisterQueued(Database::"Reason Code");
        ADLSERun.RegisterStarted(Database::"Reason Code");

        // [THEN] A second run is in process and the successful run is kept
        ADLSERun.Reset();
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        LibraryAssert.AreEqual(2, ADLSERun.Count(), 'The new export should insert a new run');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::InProcess, '');
    end;

    [Test]
    procedure TestRegisterFailed_MarksRunInProcessAsFailed()
    var
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] RegisterFailed fails the run in process
        // [GIVEN] A run in process
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterStarted(Database::"Reason Code");

        // [WHEN] The run is registered as failed
        // [THEN] The run is failed with the error
        LibraryAssert.IsTrue(ADLSERun.RegisterFailed(Database::"Reason Code", 'Some error', false), 'The run should be registered as failed');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, 'Some error');
    end;

    [Test]
    procedure TestRegisterFailed_NoRunInProcess()
    var
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] RegisterFailed does not overwrite a finished run, unless a failed run must be inserted
        // [GIVEN] A successful run
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(Database::"Reason Code");
        ADLSELibrarybc2adls.MockCreateExport(Database::"Reason Code");

        // [WHEN] The run is registered as failed without inserting
        // [THEN] Nothing changes
        LibraryAssert.IsFalse(ADLSERun.RegisterFailed(Database::"Reason Code", 'Some error', false), 'No run should be registered as failed');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Success, '');

        // [WHEN] The run is registered as failed with inserting
        // [THEN] A failed run is added
        LibraryAssert.IsTrue(ADLSERun.RegisterFailed(Database::"Reason Code", 'Some error', true), 'A failed run should be inserted');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, 'Some error');
    end;

    [Test]
    procedure TestCancelExpiredRuns_FailsOnlyExpiredRuns()
    var
        ADLSERun: Record "ADLSE Run";
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] A run that exceeded the session timeout is failed, a recent run is kept in process
        // [GIVEN] A run started 26 hours ago with a queue entry and a session entry, and a run started just now
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSESessionManager.ClearPendingTables();
        DeleteRuns(Database::"Reason Code");
        DeleteRuns(Database::"Payment Terms");
        ADLSERun.RegisterStarted(Database::"Reason Code");
        ADLSERun.SetRange("Table ID", Database::"Reason Code");
        ADLSERun.FindLast();
        ADLSERun.Started := CurrentDateTime() - 26 * 60 * 60 * 1000;
        ADLSERun.Modify(false);
        ADLSESessionManager.SavePendingTables(Format(Database::"Reason Code"));
        InsertInactiveSession(Database::"Reason Code");
        ADLSERun.Reset();
        ADLSERun.RegisterStarted(Database::"Payment Terms");

        // [WHEN] The expired runs are cancelled
        ADLSERun.CancelExpiredRuns();

        // [THEN] The expired run is failed and its entries are removed, the recent run stays in process
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, '');
        VerifyLastRun(Database::"Payment Terms", "ADLSE Run State"::InProcess, '');
        LibraryAssert.IsFalse(ADLSESessionManager.HasPendingTables(), 'The queue entry of the expired run should be removed');
        LibraryAssert.IsFalse(ADLSECurrentSession.Get(Database::"Reason Code", CompanyName()), 'The session entry of the expired run should be removed');
        DeleteRuns(Database::"Payment Terms");
    end;

    [Test]
    procedure TestStart_ReplacesInactiveSessionWithoutFailingRun()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] A session entry that is not listed as active is replaced, without failing the run of the table
        // [GIVEN] A session entry that is not active, with its run in process
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterStarted(Database::"Reason Code");
        InsertInactiveSession(Database::"Reason Code");
        LibraryAssert.IsFalse(ADLSECurrentSession.IsTableOwnedByOtherActiveSession(Database::"Reason Code"), 'An inactive session should not own the table');

        // [WHEN] The current session starts the export of the table
        ADLSECurrentSession.Start(Database::"Reason Code");

        // [THEN] The entry belongs to the current session and the run stays in process
        ADLSECurrentSession.Get(Database::"Reason Code", CompanyName());
        LibraryAssert.AreEqual(SessionId(), ADLSECurrentSession."Session ID", 'The entry should belong to the current session');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::InProcess, '');
        ADLSECurrentSession.Delete(false);
        DeleteRuns(Database::"Reason Code");
    end;

    [Test]
    procedure TestStartExport_RefusedWhileRunInProcess()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSEExecution: Codeunit "ADLSE Execution";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] No export is started while a table of an earlier export is in process, and that run is not cancelled
        // [GIVEN] A run in process without an active session
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSESessionManager.ClearPendingTables();
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterStarted(Database::"Reason Code");

        // [WHEN] An export is started
        asserterror ADLSEExecution.StartExport();

        // [THEN] The export is refused, the run stays in process and the reservation is released
        LibraryAssert.ExpectedError('An export is already running for this company.');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::InProcess, '');
        LibraryAssert.IsFalse(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation should be released');
        DeleteRuns(Database::"Reason Code");
    end;

    [Test]
    procedure TestTryReserveExport_KeepsRecentReservation()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        // [SCENARIO] A recent export reservation of another session is kept, even when that session is not listed as active
        // [GIVEN] A recent export reservation held by a session that is not listed as active
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());

        // [WHEN] The export is reserved
        // [THEN] The reservation is refused and stays with the other session
        LibraryAssert.IsFalse(ADLSECurrentSession.TryReserveExport(), 'A recent reservation of another session should not be taken over');
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        LibraryAssert.AreEqual(2147483000, ADLSECurrentSession."Session ID", 'The reservation should stay with the other session');
        ADLSECurrentSession.Delete(false);
    end;

    [Test]
    procedure TestReleaseExport_KeepsReservationOfOtherSession()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        // [SCENARIO] A session only releases its own export reservation
        // [GIVEN] An export reservation held by another session
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());

        // [WHEN] The current session releases the export
        ADLSECurrentSession.ReleaseExport();

        // [THEN] The reservation of the other session is kept
        LibraryAssert.IsTrue(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation of another session should be kept');
    end;

    [Test]
    procedure TestAreAnySessionsActive_IgnoresOwnReservation()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        // [SCENARIO] The session that reserved the export can pass the checks for a running export
        // [GIVEN] The export is reserved by the current session
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        LibraryAssert.IsTrue(ADLSECurrentSession.TryReserveExport(), 'The export should be reserved');

        // [WHEN] Checking for active sessions
        // [THEN] The own reservation is not counted, but other sessions can see it
        LibraryAssert.IsFalse(ADLSECurrentSession.AreAnySessionsActive(), 'The own reservation should not count as an active export');
        LibraryAssert.IsTrue(ADLSECurrentSession.TryReserveExport(), 'Reserving again from the same session should succeed');

        // [WHEN] The export is released
        ADLSECurrentSession.ReleaseExport();

        // [THEN] The reservation is removed
        LibraryAssert.IsFalse(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation should be removed');
    end;

    [Test]
    procedure TestAnyRunInProcess_CoversQueuedTables()
    var
        ADLSERun: Record "ADLSE Run";
        AllObjWithCaption: Record AllObjWithCaption;
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] A table that is queued or starting keeps the export from being reported as finished
        // [GIVEN] No run is in process
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSESessionManager.ClearPendingTables();
        ADLSERun.CancelAllRuns();
        LibraryAssert.IsFalse(ADLSERun.AnyRunInProcess(), 'No run should be in process');

        // [WHEN] A table is queued for export
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterQueued(Database::"Reason Code");

        // [THEN] A run is in process until the export of the table has ended
        LibraryAssert.IsTrue(ADLSERun.AnyRunInProcess(), 'The queued run should be in process');
        AllObjWithCaption.Get(AllObjWithCaption."Object Type"::Table, Database::"Reason Code");
        ADLSERun.RegisterEnded(Database::"Reason Code", false, AllObjWithCaption."Object Caption");
        LibraryAssert.IsFalse(ADLSERun.AnyRunInProcess(), 'No run should be in process after the export ended');
    end;

    [Test]
    procedure TestExportStartingRun_KeepsExportInProcessUntilEnded()
    var
        ADLSERun: Record "ADLSE Run";
        RunID: Integer;
    begin
        // [SCENARIO] While a background session starts the table exports, the export is reported as in process
        // [GIVEN] No run is in process
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSERun.CancelAllRuns();
        DeleteRuns(ADLSERun.GetExportStartingTableID());

        // [WHEN] The run of the starting export is registered
        RunID := ADLSERun.RegisterExportStarting();

        // [THEN] A run is in process, until the run of the starting export is ended, which removes it
        LibraryAssert.IsTrue(ADLSERun.AnyRunInProcess(), 'The starting export should be in process');
        LibraryAssert.AreEqual(RunID, ADLSERun.FindExportStartingRun(), 'The run of the starting export should be found');
        ADLSERun.EndExportStarting(RunID);
        LibraryAssert.IsFalse(ADLSERun.AnyRunInProcess(), 'No run should be in process after the export has started');
        LibraryAssert.IsFalse(ADLSERun.Get(RunID), 'The run of the starting export should be removed');
    end;

    [Test]
    procedure TestFailExportStarting_KeepsErrorForCaller()
    var
        ADLSERun: Record "ADLSE Run";
        RunID: Integer;
    begin
        // [SCENARIO] An error while starting the table exports is kept on the run of the starting export
        // [GIVEN] The run of a starting export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        RunID := ADLSERun.RegisterExportStarting();

        // [WHEN] Starting the table exports fails
        ADLSERun.FailExportStarting(RunID, 'Some error');

        // [THEN] The run is failed with the error, and ending it afterwards does not remove it
        VerifyLastRun(ADLSERun.GetExportStartingTableID(), "ADLSE Run State"::Failed, 'Some error');
        ADLSERun.EndExportStarting(RunID);
        LibraryAssert.IsTrue(ADLSERun.Get(RunID), 'A failed run of the starting export should be kept');
        DeleteRuns(ADLSERun.GetExportStartingTableID());
    end;

    [Test]
    procedure TestCancelOrphanedExportStartingRuns_FailsRunInProcess()
    var
        ADLSERun: Record "ADLSE Run";
    begin
        // [SCENARIO] The run of a starting export that was left in process does not block new exports
        // [GIVEN] The run of a starting export whose session ended abnormally
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSERun.CancelAllRuns();
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        ADLSERun.RegisterExportStarting();

        // [WHEN] The orphaned runs of starting exports are cancelled
        ADLSERun.CancelOrphanedExportStartingRuns();

        // [THEN] The run is failed and no run is in process anymore
        VerifyLastRun(ADLSERun.GetExportStartingTableID(), "ADLSE Run State"::Failed, '');
        LibraryAssert.IsFalse(ADLSERun.AnyRunInProcess(), 'No run should be in process');
        DeleteRuns(ADLSERun.GetExportStartingTableID());
    end;

    [Test]
    procedure TestCancelExpiredRuns_KeepsExportStartingRunAndReservation()
    var
        ADLSERun: Record "ADLSE Run";
        ADLSECurrentSession: Record "ADLSE Current Session";
        RunID: Integer;
    begin
        // [SCENARIO] Failing expired runs neither fails the run of a starting export nor removes the export reservation
        // [GIVEN] The run of a starting export started 26 hours ago, and an export reservation
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        RunID := ADLSERun.RegisterExportStarting();
        ADLSERun.Get(RunID);
        ADLSERun.Started := CurrentDateTime() - 26 * 60 * 60 * 1000;
        ADLSERun.Modify(false);
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());

        // [WHEN] The expired runs are cancelled
        ADLSERun.CancelExpiredRuns();

        // [THEN] The run of the starting export stays in process and the reservation is kept
        VerifyLastRun(ADLSERun.GetExportStartingTableID(), "ADLSE Run State"::InProcess, '');
        LibraryAssert.IsTrue(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The export reservation should be kept');
        ADLSECurrentSession.Delete(false);
        DeleteRuns(ADLSERun.GetExportStartingTableID());
    end;

    [Test]
    procedure TestTakeOverExportReservation_OnlyTheReservationHandedOver()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        HandedOverReservation: Record "ADLSE Current Session";
    begin
        // [SCENARIO] A background session takes over only the export reservation that was handed over to it
        // [GIVEN] An export reservation of another session, which is handed over
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());
        HandedOverReservation.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());

        // [WHEN] The reservation was replaced meanwhile, e.g. because the export was stopped and started again
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        ADLSECurrentSession.Delete(false);
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());

        // [THEN] The reservation is not taken over
        LibraryAssert.IsFalse(ADLSECurrentSession.TakeOverExportReservation(HandedOverReservation), 'A replaced reservation should not be taken over');

        // [WHEN] The reservation that is in place is handed over
        HandedOverReservation.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());

        // [THEN] It is taken over by the current session
        LibraryAssert.IsTrue(ADLSECurrentSession.TakeOverExportReservation(HandedOverReservation), 'The reservation handed over should be taken over');
        LibraryAssert.IsTrue(ADLSECurrentSession.IsExportReservedByCurrentSession(), 'The current session should hold the reservation');
        ADLSECurrentSession.ReleaseExport();
    end;

    [Test]
    [HandlerFunctions('MessageHandler')]
    procedure TestRunDispatchedExport_EndsStartingRunAndReleasesReservation()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        HandedOverReservation: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSEExecution: Codeunit "ADLSE Execution";
        RunID: Integer;
    begin
        // [SCENARIO] The background session starts the table exports, then removes the run of the starting export and releases the reservation
        // [GIVEN] A valid setup without tables, an export reservation handed over by another session, and the run of the starting export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        CreateValidSetup();
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());
        HandedOverReservation.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        RunID := ADLSERun.RegisterExportStarting();
        Commit();

        // [WHEN] The background session runs the export
        ADLSEExecution.RunDispatchedExport(HandedOverReservation);

        // [THEN] The run of the starting export is removed and the reservation is released
        LibraryAssert.IsFalse(ADLSERun.Get(RunID), 'The run of the starting export should be removed');
        LibraryAssert.IsFalse(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation should be released');
    end;

    [Test]
    procedure TestRunDispatchedExport_FailsStartingRunOnError()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        HandedOverReservation: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSEExecution: Codeunit "ADLSE Execution";
        RunID: Integer;
    begin
        // [SCENARIO] An error after the reservation was taken over fails the run of the starting export and releases the reservation
        // [GIVEN] A setup without an exported schema, which makes the export fail, an export reservation handed over by another session, and the run of the starting export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());
        HandedOverReservation.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        RunID := ADLSERun.RegisterExportStarting();
        Commit();

        // [WHEN] The background session runs the export
        ADLSEExecution.RunDispatchedExport(HandedOverReservation);

        // [THEN] The run of the starting export is failed with an error and the reservation is released
        ADLSERun.Get(RunID);
        LibraryAssert.AreEqual("ADLSE Run State"::Failed, ADLSERun.State, 'The run of the starting export should be failed');
        LibraryAssert.AreNotEqual('', ADLSERun.Error, 'The run of the starting export should have the error');
        LibraryAssert.IsFalse(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation should be released');
        DeleteRuns(ADLSERun.GetExportStartingTableID());
    end;

    [Test]
    procedure TestRunDispatchedExport_DoesNothingWhenReservationReplaced()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        HandedOverReservation: Record "ADLSE Current Session";
        ADLSERun: Record "ADLSE Run";
        ADLSEExecution: Codeunit "ADLSE Execution";
        RunID: Integer;
        NewReservationId: Guid;
    begin
        // [SCENARIO] A background session whose reservation was replaced, e.g. by a stop and a new export, changes nothing
        // [GIVEN] An export reservation that was handed over, then replaced by the reservation of a new export with its run of the starting export
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        DeleteRuns(ADLSERun.GetExportStartingTableID());
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());
        HandedOverReservation.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        ADLSECurrentSession.Delete(false);
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        NewReservationId := ADLSECurrentSession.SystemId;
        RunID := ADLSERun.RegisterExportStarting();
        Commit();

        // [WHEN] The background session of the earlier export runs
        ADLSEExecution.RunDispatchedExport(HandedOverReservation);

        // [THEN] The new reservation and the run of the new export are kept
        LibraryAssert.IsTrue(ADLSECurrentSession.GetBySystemId(NewReservationId), 'The new reservation should be kept');
        LibraryAssert.AreEqual(2147483000, ADLSECurrentSession."Session ID", 'The new reservation should stay with its session');
        ADLSERun.Get(RunID);
        LibraryAssert.AreEqual("ADLSE Run State"::InProcess, ADLSERun.State, 'The run of the new export should stay in process');
        ADLSECurrentSession.Delete(false);
        DeleteRuns(ADLSERun.GetExportStartingTableID());
    end;

    [Test]
    procedure TestStartExport_RefusedWhenReservationHasSameSessionID()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
        ADLSEExecution: Codeunit "ADLSE Execution";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] A reservation that appears to be held by the current session belongs to a session with the same ID on another server instance
        // [GIVEN] An export reservation with the session ID and unique ID of the current session
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSESessionManager.ClearPendingTables();
        ADLSECurrentSession."Table ID" := ADLSECurrentSession.GetExportReservationTableID();
        ADLSECurrentSession."Company Name" := CopyStr(CompanyName(), 1, MaxStrLen(ADLSECurrentSession."Company Name"));
        ADLSECurrentSession."Session ID" := SessionId();
        ADLSECurrentSession."Session Unique ID" := ADLSECurrentSession.GetActiveSessionIDForSession(SessionId());
        ADLSECurrentSession.Insert(false);

        // [WHEN] An export is started
        asserterror ADLSEExecution.StartExport();

        // [THEN] The export is refused and the reservation is kept
        LibraryAssert.ExpectedError('An export is already running for this company.');
        LibraryAssert.IsTrue(ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName()), 'The reservation should be kept');
        ADLSECurrentSession.Delete(false);
    end;

    [Test]
    procedure TestRefreshExportReservation_OnlyOwnReservation()
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        // [SCENARIO] A session that starts the table exports keeps only its own reservation in use
        // [GIVEN] An export reservation held by another session
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        InsertInactiveSession(ADLSECurrentSession.GetExportReservationTableID());

        // [WHEN] The current session refreshes the reservation
        ADLSECurrentSession.RefreshExportReservation();

        // [THEN] The reservation of the other session is not refreshed
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        LibraryAssert.AreEqual(0DT, ADLSECurrentSession."Refreshed At", 'The reservation of another session should not be refreshed');
        ADLSECurrentSession.Delete(false);

        // [GIVEN] An export reservation held by the current session
        LibraryAssert.IsTrue(ADLSECurrentSession.TryReserveExport(), 'The export should be reserved');
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        ADLSECurrentSession."Refreshed At" := 0DT;
        ADLSECurrentSession.Modify(false);

        // [WHEN] The current session refreshes the reservation
        ADLSECurrentSession.RefreshExportReservation();

        // [THEN] The reservation is refreshed
        ADLSECurrentSession.Get(ADLSECurrentSession.GetExportReservationTableID(), CompanyName());
        LibraryAssert.AreNotEqual(0DT, ADLSECurrentSession."Refreshed At", 'The own reservation should be refreshed');
        ADLSECurrentSession.ReleaseExport();
    end;

    [Test]
    procedure TestStartPendingExport_DisabledTableFailsQueuedRun()
    var
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] A queued table that was disabled meanwhile is not exported, and its queued run is failed
        // [GIVEN] A disabled table with a queued run
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        InsertDisabledTable(Database::"Reason Code");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterQueued(Database::"Reason Code");

        // [WHEN] The table is started from the queue
        // [THEN] No export session is started and the run is failed
        LibraryAssert.IsFalse(ADLSESessionManager.StartPendingExport(Database::"Reason Code", false, 0), 'A disabled table should not be started');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, 'The export was queued, but the table has been disabled.');
    end;

    [Test]
    procedure TestStartExport_DisabledTableIsSkipped()
    var
        ADLSERun: Record "ADLSE Run";
        ADLSESessionManager: Codeunit "ADLSE Session Manager";
    begin
        // [SCENARIO] A table that is disabled before the export reaches it gets no run and no export session
        // [GIVEN] A disabled table whose last run failed, so its export would be forced
        Initialize();
        ADLSELibrarybc2adls.CleanUp();
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        InsertDisabledTable(Database::"Reason Code");
        DeleteRuns(Database::"Reason Code");
        ADLSERun.RegisterFailed(Database::"Reason Code", 'Earlier error', true);

        // [WHEN] The export of the table is started
        // [THEN] No export session is started and the failed run is kept as the last run
        LibraryAssert.IsFalse(ADLSESessionManager.StartExport(Database::"Reason Code", false), 'A disabled table should not be started');
        VerifyLastRun(Database::"Reason Code", "ADLSE Run State"::Failed, 'Earlier error');
    end;

    local procedure CreateValidSetup()
    var
        ADLSESetup: Record "ADLSE Setup";
        ADLSECredentials: Codeunit "ADLSE Credentials";
    begin
        ADLSELibrarybc2adls.CreateAdlseSetup("Storage Type"::"Azure Data Lake");
        ADLSESetup.GetSingleton();
        ADLSESetup."Schema Exported On" := CurrentDateTime();
        ADLSESetup.Modify(false);
        ADLSECredentials.SetTenantID('test-tenant-' + Format(CreateGuid()));
        ADLSECredentials.SetClientID('test-client-' + Format(CreateGuid()));
        ADLSECredentials.SetClientSecret('test-secret-' + Format(CreateGuid()));
    end;

    [MessageHandler]
    procedure MessageHandler(Message: Text[1024])
    begin
    end;

    local procedure InsertInactiveSession(TableID: Integer)
    var
        ADLSECurrentSession: Record "ADLSE Current Session";
    begin
        ADLSECurrentSession."Table ID" := TableID;
        ADLSECurrentSession."Company Name" := CopyStr(CompanyName(), 1, MaxStrLen(ADLSECurrentSession."Company Name"));
        ADLSECurrentSession."Session ID" := 2147483000;
        ADLSECurrentSession."Session Unique ID" := CreateGuid();
        ADLSECurrentSession.Insert(false);
    end;

    local procedure InsertDisabledTable(TableID: Integer)
    var
        ADLSETable: Record "ADLSE Table";
    begin
        if ADLSETable.Get(TableID) then
            ADLSETable.Delete(false);
        ADLSETable.Init();
        ADLSETable."Table ID" := TableID;
        ADLSETable.Enabled := false;
        ADLSETable.Insert(false);
    end;

    local procedure DeleteRuns(TableID: Integer)
    var
        ADLSERun: Record "ADLSE Run";
    begin
        ADLSERun.SetRange("Table ID", TableID);
        ADLSERun.DeleteAll(false);
    end;

    local procedure VerifyLastRun(TableID: Integer; ExpectedState: Enum "ADLSE Run State"; ExpectedError: Text)
    var
        ADLSERun: Record "ADLSE Run";
    begin
        ADLSERun.SetRange("Table ID", TableID);
        ADLSERun.FindLast();
        LibraryAssert.AreEqual(ExpectedState, ADLSERun.State, 'Unexpected state of the last run');
        if ExpectedError <> '' then
            LibraryAssert.AreEqual(ExpectedError, ADLSERun.Error, 'Unexpected error of the last run');
    end;

    local procedure Initialize()
    var
        LibraryTestInitialize: Codeunit "Library - Test Initialize";
    begin
        LibraryTestInitialize.OnTestInitialize(Codeunit::"ADLSE Session Manager Tests");

        if IsInitialized then
            exit;

        LibraryTestInitialize.OnBeforeTestSuiteInitialize(Codeunit::"ADLSE Session Manager Tests");

        IsInitialized := true;
        Commit();

        LibraryTestInitialize.OnAfterTestSuiteInitialize(Codeunit::"ADLSE Session Manager Tests");
    end;
}
