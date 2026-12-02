unsafe extern "C" {
    fn add(a: i32, b: i32) -> i32;
}

#[derive(serde::Serialize)]
struct Answer {
    sum: i32,
}

fn main() {
    let answer = Answer {
        sum: unsafe { add(2, 3) },
    };
    println!("my-service {}", answer.sum);
}
