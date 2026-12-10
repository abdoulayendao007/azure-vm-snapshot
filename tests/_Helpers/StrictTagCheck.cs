using System.Collections;

// Reproduces what the Az module does with -Tag: a C# cast of every key and value to string.
// A value that PowerShell wrapped in a PSObject (for example the output of Get-Date -Format)
// fails here exactly as it fails in New-AzSnapshotConfig.
public static class StrictTagCheck
{
    public static int Check(Hashtable tags)
    {
        int length = 0;
        foreach (DictionaryEntry entry in tags)
        {
            string key = (string)entry.Key;
            string value = (string)entry.Value;
            length += key.Length + (value == null ? 0 : value.Length);
        }
        return length;
    }
}
