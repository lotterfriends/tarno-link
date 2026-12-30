import 'page_fetch.dart';

const canFetchPages = false;

Future<Fetched> fetchDirect(Uri url, FetchKind kind) =>
    throw UnsupportedError('Der Browser lässt das nicht zu');
