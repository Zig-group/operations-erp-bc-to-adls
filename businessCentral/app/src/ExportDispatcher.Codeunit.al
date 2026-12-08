// Copyright (c) Microsoft Corporation.
// Licensed under the MIT License. See LICENSE in the project root for license information.
namespace Zig.ADLSE;

/// <summary>
/// Runs in a background session that takes over the export reservation handed over to it, and starts the
/// export of the enabled tables, so that the web service call that requested the export returns right away.
/// </summary>
codeunit 11007456 "ADLSE Export Dispatcher"
{
    Access = Internal;
    TableNo = "ADLSE Current Session";

    trigger OnRun()
    var
        ADLSEExecution: Codeunit "ADLSE Execution";
    begin
        ADLSEExecution.RunDispatchedExport(Rec);
    end;
}
