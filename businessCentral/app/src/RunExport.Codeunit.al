// Copyright (c) Microsoft Corporation.
// Licensed under the MIT License. See LICENSE in the project root for license information.
namespace Zig.ADLSE;

/// <summary>
/// Runs the export of the enabled tables in isolation, so that the session starting the export
/// can always release the export reservation, also when the export fails.
/// </summary>
codeunit 11007455 "ADLSE Run Export"
{
    Access = Internal;
    TableNo = "ADLSE Table";

    trigger OnRun()
    var
        ADLSEExecution: Codeunit "ADLSE Execution";
    begin
        ADLSEExecution.SetExportStartingRunID(ExportStartingRunID);
        StartedCount := ADLSEExecution.RunExport(Rec, FailedToStartCount);
    end;

    var
        StartedCount: Integer;
        FailedToStartCount: Integer;
        ExportStartingRunID: Integer;

    /// <summary>
    /// Sets the run of the starting export that is kept up to date while the table exports are started.
    /// </summary>
    procedure SetExportStartingRunID(RunID: Integer)
    begin
        ExportStartingRunID := RunID;
    end;

    procedure GetStartedCount(): Integer
    begin
        exit(StartedCount);
    end;

    procedure GetFailedToStartCount(): Integer
    begin
        exit(FailedToStartCount);
    end;
}
