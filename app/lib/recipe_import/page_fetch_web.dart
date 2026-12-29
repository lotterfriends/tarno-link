import 'page_fetch.dart';

const canFetchPages = false;

Future<Fetched> fetchDirect(Uri url, {required bool image}) =>
    throw UnsupportedError('Der Browser lässt das nicht zu');
