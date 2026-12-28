#!/usr/bin/env python3
"""Build a single-platform OCI image by adding one file layer on top of an existing base image.

Used on master151-v3 where containerd (ctr) is available instead of a Docker daemon.
Equivalent to: FROM <base> ; COPY index.jsp /usr/local/tomcat/webapps/ROOT/index.jsp
"""
import argparse, gzip, hashlib, io, json, os, shutil, tarfile, time


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_blob(blobs_dir, digest):
    algo, hexv = digest.split(':', 1)
    assert algo == 'sha256'
    with open(os.path.join(blobs_dir, hexv), 'rb') as f:
        return f.read()


def put_blob(blobs_dir, data):
    h = sha(data)
    path = os.path.join(blobs_dir, h)
    if not os.path.exists(path):
        with open(path, 'wb') as f:
            f.write(data)
    return 'sha256:' + h, len(data)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--jsp', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--ref', required=True)
    ap.add_argument('--target', default='usr/local/tomcat/webapps/ROOT/index.jsp')
    ap.add_argument('--commit', default='unknown', help='git short sha for OCI provenance label')
    ap.add_argument('--app-version', default='v0', help='human readable APP_VERSION for OCI label')
    args = ap.parse_args()

    work = '/tmp/oci-build-tomcat-5'
    shutil.rmtree(work, ignore_errors=True)
    base_dir = os.path.join(work, 'base')
    blobs_in = os.path.join(base_dir, 'blobs', 'sha256')
    os.makedirs(blobs_in, exist_ok=True)
    with tarfile.open(args.base, 'r') as tf:
        tf.extractall(base_dir)
    assert open(os.path.join(base_dir, 'oci-layout')).read().strip()
    idx = json.load(open(os.path.join(base_dir, 'index.json')))

    def find_manifest(descs):
        for d in descs:
            mt = d.get('mediaType', '')
            if 'image.index' in mt or 'manifest.list' in mt:
                sub = json.loads(read_blob(blobs_in, d['digest']))
                found = find_manifest(sub.get('manifests', []))
                if found:
                    return found
            elif d.get('platform', {}).get('os') == 'linux' and d.get('platform', {}).get('architecture') == 'amd64':
                return d
            elif not d.get('platform') and 'image.manifest' in mt:
                return d
        return None

    mdesc = find_manifest(idx['manifests'])
    assert mdesc, 'no linux/amd64 manifest found'
    manifest = json.loads(read_blob(blobs_in, mdesc['digest']))
    cfg = json.loads(read_blob(blobs_in, manifest['config']['digest']))

    jsp_data = open(args.jsp, 'rb').read()
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w') as tf:
        ti = tarfile.TarInfo(args.target)
        ti.size = len(jsp_data)
        ti.mode = 0o644
        ti.mtime = 0
        tf.addfile(ti, io.BytesIO(jsp_data))
    raw_tar = raw.getvalue()
    diff_id = 'sha256:' + sha(raw_tar)
    gz = io.BytesIO()
    with gzip.GzipFile(fileobj=gz, mode='wb', mtime=0) as g:
        g.write(raw_tar)
    gz_data = gz.getvalue()

    out_dir = os.path.join(work, 'out')
    blobs_out = os.path.join(out_dir, 'blobs', 'sha256')
    os.makedirs(blobs_out, exist_ok=True)
    for dig in [manifest['config']['digest']] + [l['digest'] for l in manifest['layers']]:
        dst = os.path.join(blobs_out, dig.split(':', 1)[1])
        if not os.path.exists(dst):
            open(dst, 'wb').write(read_blob(blobs_in, dig))
    layer_dig, layer_size = put_blob(blobs_out, gz_data)

    cfg['rootfs']['diff_ids'].append(diff_id)
    cfg.setdefault('config', {})['Labels'] = {
        'org.opencontainers.image.title': 'tomcat-5',
        'org.opencontainers.image.revision': args.commit,
        'org.opencontainers.image.version': args.app_version,
    }
    cfg.setdefault('history', []).append({
        'created': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
        'created_by': 'COPY index.jsp /usr/local/tomcat/webapps/ROOT/index.jsp',
        'comment': 'immutable commit-SHA image build for tomcat-2 @ ' + args.commit,
    })
    cfg_data = json.dumps(cfg, separators=(',', ':')).encode()
    cfg_dig, cfg_size = put_blob(blobs_out, cfg_data)

    new_manifest = {
        'schemaVersion': 2,
        'mediaType': 'application/vnd.oci.image.manifest.v1+json',
        'config': {'mediaType': 'application/vnd.oci.image.config.v1+json', 'digest': cfg_dig, 'size': cfg_size},
        'layers': manifest['layers'] + [{
            'mediaType': 'application/vnd.oci.image.layer.v1.tar+gzip',
            'digest': layer_dig,
            'size': layer_size,
        }],
    }
    m_data = json.dumps(new_manifest, separators=(',', ':')).encode()
    m_dig, m_size = put_blob(blobs_out, m_data)

    out_index = {
        'schemaVersion': 2,
        'manifests': [{
            'mediaType': 'application/vnd.oci.image.manifest.v1+json',
            'digest': m_dig,
            'size': m_size,
            'platform': {'architecture': 'amd64', 'os': 'linux'},
            'annotations': {'org.opencontainers.image.ref.name': args.ref},
        }],
    }
    open(os.path.join(out_dir, 'oci-layout'), 'w').write('{"imageLayoutVersion":"1.0.0"}')
    open(os.path.join(out_dir, 'index.json'), 'w').write(json.dumps(out_index, separators=(',', ':')))
    with tarfile.open(args.out, 'w') as tf:
        tf.add(os.path.join(out_dir, 'oci-layout'), arcname='oci-layout')
        tf.add(os.path.join(out_dir, 'index.json'), arcname='index.json')
        for h in sorted(os.listdir(blobs_out)):
            tf.add(os.path.join(blobs_out, h), arcname='blobs/sha256/' + h)
    print('built', args.ref, 'manifest', m_dig, 'layer', layer_dig, 'size', os.path.getsize(args.out))


if __name__ == '__main__':
    main()
