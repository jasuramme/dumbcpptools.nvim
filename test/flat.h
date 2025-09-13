#pragma once

class baseClass {
};

class six {
class testClass : baseClass {
    public:
        void testMethod(float a, int b){
            int bc; 
            auto s = []() {
                return 1;
            };
        };
        void testMethod( int& a, float** b, std::string sux);
        void testMethod(float a, float b);
        testClass();
        ~testClass();
};
};
namespace testnamespace {
struct testStruct : baseClass {
        void testgethod(int a, int b);
        void testMethod(float a, float b);
        void testmethod();
        testStruct();
        testStruct(int a);
        ~testStruct();
};
}
