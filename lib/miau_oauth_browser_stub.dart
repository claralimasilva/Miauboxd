bool get available => false;

void open(Uri authorization) => throw UnsupportedError('Browser unavailable');

Uri? consume(Uri redirect) => null;

bool capture(Uri redirect) => false;
