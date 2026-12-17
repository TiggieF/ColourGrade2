/// Takes away what library version 5 added, so that a test can start from an older library.
let withoutVersionFive = """
    DROP TABLE removals; DROP TABLE purge_permit; DROP TABLE blob_sweeps; DROP TABLE converted_originals;
    DROP INDEX events_by_project; DROP INDEX edges_by_child;
    """
